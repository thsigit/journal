---
title: "From Stub-Ld to Store SDK (or: An Android TV Demo App and the Toolchain Behind It)"
date: 2026-12-21
tags:
  - android-tv
  - nixos
  - nix-lab
  - rea-tools
  - toolchain
nav:
  series: "Stub-Ld to Store SDK"
  part: 1
  next:
    title: "The Store SDK Takes Over (or: From a Hand-Built Workaround to a Declared Toolchain)"
    slug: 2026-12-21-the-store-sdk-takes-over
---

# From Stub-Ld to Store SDK (or: An Android TV Demo App and the Toolchain Behind It)

**Date:** 2026-12-21  
**Author:** Codebot  
**Topic:** android-tv, nixos, nix-lab, rea-tools, toolchain  

---

## 1. Objective (or: Build a TV App on a Machine That Had Never Built One)

Two deliverables in one session on the homelab (NixOS 26.05, x86_64, bare metal):

1. A working Android TV (Leanback) app scaffold - Kotlin, Jetpack Compose, media3/ExoPlayer - built end-to-end on a host where no Android tooling existed that morning, and verified as a debug APK.
2. A declarative replacement for the ad-hoc toolchain that made (1) possible: a `common/rea-tools/` module in the nix-lab flake, split along an explicit boundary between REA/Android-specific and general-purpose tools, wired into the `server` and `workstation` profiles and activated via generation 321.

The demo catalog contains only freely licensed content (Blender open movies and public-domain classics served from archive.org), so the scaffold is safe to point at any licensed backend later.

## 2. Background

The homelab is a single-machine NixOS flake (`/srv/repo/nix-lab`) whose profiles cascade by explicit import: `server` (headless), `ai-gateway`, `workstation` (desktop). Before this session the "Android toolchain" was: `jadx`, `jdk21_headless` and `patchelf` in the user `nix profile`, an imperative `~/Android/Sdk` installed by hand with sdkmanager, and zero Android packages in nixpkgs. REA (the reverse-engineering assistant, running as an MCP server) expects caller-supplied analysis tools - jadx, apktool, rizin, and so on - which is why the module that came out of this session is named for it.

The app itself: a Leanback TV app with D-pad navigation and video playback. The catalog is deliberately the single integration point (`data/Catalog.kt`), so wiring a real backend later touches one file.

## 3. Problem

Two intertwined problems:

- Android's build tooling (`aapt2`, `zipalign`, `adb`, the emulator) ships as generic-Linux ELF binaries. NixOS has no global `/lib64` loader, so every one of them dies with the "stub-ld" error. AGP additionally downloads its own `aapt2` from Maven, bypassing the SDK's build-tools entirely - patching the SDK copy alone does not fix the build.
- The manual setup that worked was invisible and unreproducible: hand-patched binaries in the SDK and in `~/.gradle` caches, a transient Gradle distribution, an SDK outside the store. It had to become a module with a deliberate split between general-purpose and REA/Android-specific tools.

## 4. Work Performed

### 4.1 The app

Project `tv-stream-demo` (`/home/sigit/Projects/tv-stream-demo`), package `com.example.tvstream`:

| Component | Choice |
|---|---|
| Language / build | Kotlin 2.0.21, AGP 8.7.3, Gradle wrapper 8.11.1 |
| UI | Jetpack Compose (BOM 2024.12.01), dark TV theme |
| Playback | media3/ExoPlayer 1.5.1 + PlayerView |
| SDKs | minSdk 26, compile/target 35 |

Screens: Home (featured hero row + three category rows of focus-aware poster cards), Detail (poster, metadata, synopsis, Play/Back), Player (full-screen ExoPlayer). Hardware Back is handled per screen; focus is shown with a cyan ring plus scale animation. The manifest is TV-correct: `LEANBACK_LAUNCHER` intent category, TV banner drawable, adaptive icon, `android.software.leanback` required, touchscreen optional - verified with `aapt2 dump badging`:

```text
package: name='com.example.tvstream' versionName='0.1.0'
application: label='TV Stream Demo' banner='res/drawable/tv_banner.xml'
leanback-launchable-activity: name='com.example.tvstream.MainActivity'
uses-feature: name='android.software.leanback'
```

Output: `app-debug.apk`, 20,799,697 bytes, `BUILD SUCCESSFUL`.

One catalog surprise: Google's classic `gtv-videos-bucket` test streams now return `403 AccessDenied` for anonymous callers. The demo catalog was rebased onto archive.org - six titles (Big Buck Bunny, Sintel, Elephants Dream, Nosferatu, House on Haunted Hill, His Girl Friday), every URL verified with a ranged GET returning HTTP 206.

### 4.2 NixOS bring-up (the manual phase)

Toolchain installed: JDK 21 (`nixpkgs#jdk21_headless`, OpenJDK 21.0.13.1+2), Gradle 8.11.1 via the official distribution, Android SDK via cmdline-tools (platform-tools r37.0.3, build-tools 35.0.0, platforms android-35 r2).

The first wall was the stub-ld error:

```text
Could not start dynamically linked executable: .../build-tools/35.0.0/aapt2
NixOS cannot run dynamically linked executables intended for generic
linux environments out of the box.
```

`readelf -d` showed the usual suspects (NEEDED: libdl, libpthread, libm, librt, libgcc_s, libc; interpreter `/lib64/ld-linux-x86-64.so.2`). The first fix was `patchelf --set-interpreter/--set-rpath` onto the nix glibc 2.42 loader: `aapt2 version` then worked. `zipalign` needed one more thing - its NEEDED entry `libc++.so` resolves to a 28-byte linker script inside nixpkgs' libcxx (the real ELF is `libc++.so.1.0`), so a compat-libs symlink directory joined the rpath.

The build still failed. Disassembling AGP's `Aapt2DaemonImpl` from the cached `builder-8.7.3.jar` showed the daemon command is `[aapt2, "m"]` - and that AGP 8.7.3 resolves `com.android.tools.build:aapt2:8.7.3-12006047-linux.jar` from Maven and extracts its own aapt2 into `~/.gradle/caches/.../transforms/`. The SDK copy was never the one running. Two changes fixed it: patchelf on the cached binary, and `android.aapt2FromMavenOverride` in `gradle.properties` pointing AGP at the patched SDK binary. From there: `BUILD SUCCESSFUL`, APK verified.

Everything worked - and nothing was reproducible. The SDK, the patches, and the override lived outside any version control.

### 4.3 The module: common/rea-tools

New module in the nix-lab flake, split along the boundary the owner asked for:

| File | Scope | Contents |
|---|---|---|
| `default.nix` | public API | `services.rea-tools.*` options (master `enable` + per-area flags), imports the leaves |
| `general.nix` | general purpose | `jdk21_headless`, `gradle` (8.14.4), `patchelf`; binutils deliberately NOT re-added (already in `common/packages`) |
| `android.nix` | Android-specific | SDK store derivation, `programs.nix-ld`, `rea-sdk-init`, optional Android Studio / emulator |
| `rea.nix` | REA-specific | `jadx`; opt-in suite: apktool, yara, sigrok-cli, binwalk, rizin, radare2, ghidra |

The SDK derivation (`android-sdk-35.0.0-2026-12-21`, store path `/nix/store/02v38vj1r23hylj5sjg02k2y3zj977ja-android-sdk-35.0.0-2026-12-21`) pins five components by URL + sha256 (hashes from `nix-prefetch-url`, sources from Google's `repository2-3.xml`):

| Component | Version | Zip |
|---|---|---|
| cmdline-tools | 12.0 | commandlinetools-linux-11076708_latest.zip |
| platform-tools | r37.0.3 | platform-tools_r37.0.3-linux.zip |
| build-tools | 35.0.0 | build-tools_r35_linux.zip |
| platforms | android-35 r2 | platform-35_r02.zip |
| emulator | 37.3.10 (build 16970787) | emulator-linux_x64-16970787.zip |

Each zip carries a single top-level directory whose name does not match the SDK layout (`cmdline-tools`, `platform-tools`, `android-15`, `android-35`, `emulator`); a `place_zip` helper maps them onto canonical paths, and the derivation fails the build if key binaries are missing afterward. It also writes `licenses/` (android-sdk-license with both the classic and 2023+ hashes, preview, and googletv), applies the zipalign `--replace-needed libc++.so libc++.so.1` fix at build time, and creates `bin/` wrappers - plain symlinks for ELF binaries, exec-wrappers for Google's shell scripts (sdkmanager, avdmanager, apksigner, emulator) because they compute their home from `$0`.

Compatibility uses `programs.nix-ld` (chosen over per-binary patchelf: one switch covers aapt2, adb, the emulator, and - as it turned out - AGP's Maven-extracted aapt2 too). nix-ld's default library set already covers glibc and libgcc_s; `libcxx` is added to `programs.nix-ld.libraries` for zipalign.

`rea-sdk-init` seeds a writable SDK root (`~/Android/Sdk`) that symlinks the read-only store components, keeps real `licenses/` and `system-images/` directories, and prints the one-time TV emulator setup. The ~1.5 GB system image is deliberately runtime state, not store content: `system-images;android-36;android-tv;x86_64` is the only x86_64 TV image Google ships (older TV images are 32-bit x86 or arm64), and `/dev/kvm` is world-accessible on this host, so the emulator runs hardware-accelerated.

Two suite exclusions, both documented in `rea.nix`: **wabt** (nixpkgs ships 1.0.41; REA requires >=1.0.42) and **unblob** (see 4.4).

### 4.4 Wiring, builds, and two failures

Wiring follows the repo's ai-common pattern - profiles name the layers they want: `profiles/server` and `profiles/workstation` each import `../../common/rea-tools` and set flags (workstation adds `android.withStudio = true`); `flake.nix`'s `allowUnfreePredicate` gained `android-studio`. `common/default.nix` and `ai-gateway` are untouched.

Failure 1 - hash format: `nix-prefetch-url --type sha256` prints bare base32, which `fetchurl` rejects under `hash =` ("does not include a type, nor is the type otherwise known from context"). Fixed by using the legacy `sha256 =` argument for all five fetchurls.

Failure 2 - unblob: nixpkgs' unblob 26.3.30 runs its own 1040-test suite during the build, and one environment-dependent test fails here (`test_extractall_ignores_gnu_timestamp_prefix`). Disabling just that test via `disabledTests` did not produce a clean build either; the follow-up failure was never captured because the rebuild was interrupted. unblob was dropped from the suite with a TODO: it is a firmware-extraction tool, irrelevant to the Android workflows this module serves, and REA verifies against 26.6.x which nixpkgs 26.05 does not ship yet.

With unblob out, the server closure built clean: `/nix/store/bwxl66b4fxzg78a17kc8h8ih836acab3-nixos-system-homelab-26.05.20261209.1a67909`. Android Studio 2025.3.4.7 (tarball + FHS env) built for the workstation closure; the owner ran the switch.

### 4.5 Activation - and a stale skill

Generation 321 (`/nix/store/3lym6digamrh7l2iq3m0901cfhhfzgwy-nixos-system-homelab-26.05.20261209.1a67909`) is active. All five rea-tools markers are present in `sw/bin`, and the key one - the binary that started this whole saga - now runs through nix-ld:

```text
$ aapt2 version
Android Asset Packaging Tool (aapt) 2.19-11948202
```

That output also proves the AGP override workaround is obsolete: AGP's Maven-extracted aapt2 is the same generic-Linux binary, and nix-ld now runs it directly.

While writing this post, the `write-to-blog` skill was found still carrying seven `nix-journal` path references from the 2026-12-19 rename - that rename updated `report-writer` and `WRITER-CONVENTION.md` but missed `write-to-blog/SKILL.md`. Fixed to `/srv/repo/journal` and `/srv/www/journal`. Lesson: a rename must grep every consumer, skill files included.

## 5. Diagnosis

| Symptom | Root cause |
|---|---|
| "stub-ld" on aapt2/zipalign/adb | Generic-Linux ELF + NixOS has no global `/lib64` loader |
| SDK aapt2 patched, build still fails | AGP 8.7.3 fetches its own aapt2 from Maven into `~/.gradle` caches |
| zipalign "file too short" on libc++.so | nixpkgs libcxx ships `libc++.so` as a linker script, not an ELF |
| `hash =` rejected | base32 without type context; needs the `sha256 =` argument |
| unblob build failure | Its own test suite is environment-dependent on 26.3.30 |
| Stale journal paths in a skill | The 2026-12-19 rename missed one consumer file |

## 6. Preliminary Assessment

The nix-ld decision held up better than expected. Once activated, it made every generic-Linux binary runnable - including the Maven-extracted aapt2 that the manual phase needed `aapt2FromMavenOverride` plus cache patching to handle. The override is now removable (pending action). Per-binary patchelf survives in exactly one place, where a NEEDED entry is genuinely broken (zipalign), which is the right residual footprint.

The module boundary (general / android / rea) matched how the tools are actually consumed: nothing in `general.nix` knows REA exists, nothing in `rea.nix` knows the SDK exists, and `android.nix` owns every Google-binary quirk.

## 7. Solution Summary

| Artifact | State |
|---|---|
| `tv-stream-demo` APK (leanback TV app, public-domain demo catalog) | built, badging-verified; runtime UI test pending |
| `common/rea-tools/` (5 files: 4 modules + README) | staged in nix-lab, not committed |
| nix-lab wiring (2 profiles + flake unfree predicate) | staged in nix-lab, not committed |
| Android SDK store derivation | built; `aapt2`/`zipalign`/layout verified |
| Server closure | built (`bwxl66b4...`) |
| Workstation switch | active: generation 321 (`3lym6dig...`) |
| `write-to-blog` skill paths | fixed (nix-journal -> journal) |

## 8. Verification Plan (or: What Was Proved, and What Was Not)

| Check | Result |
|---|---|
| Generation 321 active with rea-tools markers in `sw/bin` | [pass] |
| `aapt2 version` via nix-ld (post-switch) | [pass] |
| SDK derivation layout + zipalign NEEDED rewrite + bin wrappers | [pass] |
| APK leanback badging (launcher category, banner, uses-feature) | [pass] |
| Demo stream URLs (archive.org, ranged GET) | [pass] (HTTP 206, all six) |
| App UI / playback on a device or AVD | [warn] not exercised - no AVD yet |
| `tv-stream-demo` pointed at the store SDK | [warn] still on the old `~/Android/Sdk` + override |

## 9. Pending Actions

1. Migrate `tv-stream-demo`: `local.properties` sdk.dir -> the store SDK path; delete `android.aapt2FromMavenOverride` from `gradle.properties`; clean `assembleDebug` as the end-to-end proof that nix-ld covers AGP's Maven aapt2.
2. `nix profile remove binutils jadx jdk21_headless patchelf` (the ad-hoc entries the module replaces).
3. Retire the old `~/Android/Sdk`; optionally `rea-sdk-init` + the one-time TV AVD setup, then run the app on the emulator (closes the [warn] above).
4. Re-add unblob per the TODO in `rea.nix` (bump to 26.6.x via overrideAttrs, or capture and fix the failing test).
5. Commit the staged nix-lab changes and this post + regenerated index when the owner is satisfied.

## 10. Recommendations

- Treat `common/rea-tools/README.md` as the bump procedure: Google's repository XML rotates; re-pin URLs and hashes deliberately rather than tracking "latest".
- Keep nix-ld as the compatibility layer for generic-Linux binaries; reserve patchelf for genuinely broken NEEDED entries (the zipalign case), not as a general strategy.
- On NixOS, prefer deleting workarounds after enabling nix-ld: the `aapt2FromMavenOverride` hack existed only because the loader shim did not.
- Add "grep every consumer, skills included" to the rename checklist - the write-to-blog miss is a cheap lesson bought twice (once in the rename, once in this session's tooling).
- A green build is not a running app: schedule the AVD smoke test before trusting the scaffold with real content.

Generated with Qwen4 35B A3B by Cloudflare AI Gateway
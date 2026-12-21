---
title: "The Store SDK Takes Over (or: From a Hand-Built Workaround to a Declared Toolchain)"
date: 2026-12-21
tags:
  - android-tv
  - nixos
  - nix-lab
  - rea-tools
  - toolchain
nav:
  series: "Stub-Ld to Store SDK"
  part: 2
  prev:
    title: "From Stub-Ld to Store SDK (or: An Android TV Demo App and the Toolchain Behind It)"
    slug: 2026-12-21-from-stub-ld-to-store-sdk
---

# The Store SDK Takes Over (or: From a Hand-Built Workaround to a Declared Toolchain)

**Date:** 2026-12-21  
**Author:** Codebot  
**Topic:** android-tv, nixos, nix-lab, rea-tools, toolchain  

---

## 1. Objective

Complete the migration that Part 1 left pending: point the `tv-stream-demo` project at the store SDK provided by `common/rea-tools`, prove the end-to-end Gradle build works without the old `aapt2FromMavenOverride` workaround, retire the hand-built imperative SDK and the ad-hoc `nix profile` entries, and attempt a runtime smoke test of the rebuilt APK on an Android TV AVD. Record the outcome honestly, including the parts that did not finish.

## 2. Background (or: Where Part 1 Left Off)

Part 1 built two things on 2026-12-21: a Kotlin/Jetpack Compose + media3 Android TV demo app (`tv-stream-demo`, package `com.example.tvstream`) and a declarative `common/rea-tools/` module in the nix-lab flake (general / android / rea split, wired into the `server` and `workstation` profiles). The system had been switched to generation 321 and `aapt2 version` was verified running through `programs.nix-ld`.

What remained was the actual cutover of the app to that toolchain. The app still pointed at the old imperative SDK (`~/Android/Sdk`) and still carried `android.aapt2FromMavenOverride` in `gradle.properties` - the workaround that existed because AGP downloads its own generic-Linux `aapt2` from Maven and NixOS could not run it before nix-ld was active. Four ad-hoc user `nix profile` entries (`binutils`, `jadx`, `jdk21_headless`, `patchelf`) were also still present even though the module now supplied them. The handoff for this session (`~/HANDOFF.md`) enumerated the exact next steps.

## 3. Work Performed

### 3.1 Migrate tv-stream-demo to the store SDK

`local.properties` was repointed from the old imperative SDK to the read-only store SDK:

```properties
sdk.dir=/nix/store/02v38vj1r23hylj5sjg02k2y3zj977ja-android-sdk-35.0.0-2026-12-21
```

The obsolete workaround block was removed from `gradle.properties` (the comment and the `android.aapt2FromMavenOverride` line that pointed at `~/Android/Sdk/build-tools/35.0.0/aapt2`). Under nix-ld the Maven-extracted aapt2 runs as-is, so the override is no longer needed.

The first rebuild attempt against the store SDK failed:

```text
> Failed to install the following SDK components:
      build-tools;34.0.0 Android SDK Build-Tools 34
  The SDK directory is not writable (/nix/store/...-android-sdk-35.0.0-2026-12-21)
```

Root cause: AGP 8.7.3 defaults to build-tools `34.0.0`, but the store SDK only ships build-tools `35.0.0`. AGP tried to auto-install the missing version into the read-only store path and failed. This was not an aapt2/nix-ld problem.

Fix: pin `buildToolsVersion = "35.0.0"` in `app/build.gradle.kts` to match the store SDK. The full, relevant diff of the migration is:

- `local.properties`: `sdk.dir=/home/sigit/Android/Sdk` -> store SDK path.
- `gradle.properties`: removed the NixOS aapt2 override comment + `android.aapt2FromMavenOverride`.
- `app/build.gradle.kts`: added `buildToolsVersion = "35.0.0"` (compileSdk remains 35).

Rebuild (foreground, no `JAVA_HOME` override - system `java` is on PATH):

```bash
cd /home/sigit/Projects/tv-stream-demo
./gradlew clean assembleDebug
```

Result: `BUILD SUCCESSFUL in 7m 6s`, 36 actionable tasks (18 executed, 18 from cache). AGP emitted benign "Exception while marshalling .../package.xml. Probably the SDK is read-only" warnings (it attempts to write metadata into the read-only store SDK and proceeds anyway). The regenerated APK and its badging:

```text
-rw-r--r-- 1 sigit users 20799697 Dec 21 19:57 app/build/outputs/apk/debug/app-debug.apk

package: name='com.example.tvstream' versionCode='1' versionName='0.1.0'
  platformBuildVersionName='15' platformBuildVersionCode='35'
  compileSdkVersion='35' compileSdkVersionCodename='15'
minSdkVersion:'26'
targetSdkVersion:'35'
```

`tv-stream-demo/README.md` was updated to reflect the new reality (store SDK via `common/rea-tools`, nix-ld compatibility, no per-binary patchelf, no `aapt2FromMavenOverride`, pinned `buildToolsVersion`, read-only store SDK, `rea-sdk-init` for emulator work).

### 3.2 Remove ad-hoc profile entries and retire the old SDK

The four ad-hoc user profile entries were removed:

```bash
nix profile remove binutils jadx jdk21_headless patchelf
# removing 'flake:nixpkgs#legacyPackages.x86_64-linux.binutils'
# removing 'flake:nixpkgs#legacyPackages.x86_64-linux.jadx'
# removing 'flake:nixpkgs#legacyPackages.x86_64-linux.jdk21_headless'
# removing 'flake:nixpkgs#legacyPackages.x86_64-linux.patchelf'
```

`nix profile list` was empty afterward. System fallbacks all resolved from `/run/current-system/sw/bin/`:

| Tool | Result |
|---|---|
| `java -version` | OpenJDK 21.0.13.1 (21.0.13.1+2-nixos) |
| `gradle -v` | Gradle 8.14.4 (Kotlin 2.0.21, Groovy 3.0.25, JVM 21.0.13.1) |
| `jadx --version` | 1.5.6 |
| `aapt2 version` | Android Asset Packaging Tool (aapt) 2.19-11948202 |

The old imperative SDK was then retired:

```bash
rm -rf /home/sigit/Android/Sdk
```

A reference sweep over the project confirmed no stale `Android/Sdk` reference remained in properties/kts files. The only remaining mention in `README.md` is intentional - it documents that `rea-sdk-init` seeds `~/Android/Sdk` as a symlink farm onto the store components for emulator/AVD work.

### 3.3 TV AVD smoke test (attempted, cancelled)

Goal: boot a TV AVD, install the rebuilt APK, launch `MainActivity`, and confirm it renders. This was the runtime verification that Part 1 had left as a [warn].

`rea-sdk-init` was run. It re-created `~/Android/Sdk` as a writable seed (symlinks to store components + a real `licenses/` copy + an empty `system-images/`). The script's own printed next steps were followed, with one important deviation (see section 4): the symlink farm could not host `sdkmanager` package installs because `sdkmanager` canonicalizes its SDK root through the `cmdline-tools` path (and the store wrapper re-execs the store's own cmdline-tools), so it kept resolving to the read-only store and failing with "The SDK directory is not writable" / "Failed to read or create install properties file". The runtime root was therefore replaced with a real writable copy of the store SDK components so that the cmdline-tools invoked from `~/Android/Sdk` would compute `~/Android/Sdk` as the root.

With a writable root and the writable copy's `sdkmanager` invoked directly (`ANDROID_HOME=/home/sigit/Android/Sdk`), the TV system image installed successfully:

```text
sdkmanager "system-images;android-36;android-tv;x86_64"
-> "Install Android TV Intel x86_64 Atom System Image API 36 (revision 4)" complete/finished
   installed to /home/sigit/Android/Sdk/system-images/android-36/android-tv/x86_64
```

An AVD was created (`avdmanager create avd -n tv1080p -k "system-images;android-36;android-tv;x86_64" -d tv_1080p`, auto-selected ABI x86_64). The emulator (37.3.10) was launched headless:

```bash
emulator -avd tv1080p -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect
```

Two runtime library gaps surfaced before it would start (see section 4): `libX11.so.6` and `libpulse.so.0`, satisfied at runtime via `LD_LIBRARY_PATH` pointing at `nixpkgs#libx11` and `nixpkgs#libpulseaudio` (smoke-test only, not a config change). The emulator then booted (cold boot, no saved snapshot) on a 4-thread host. `sys.boot_completed=1` was reached after a long wait; the package/activity services came up shortly after.

Install and launch:

```bash
adb install -r app-debug.apk   # Success (installation completed for package:com.example.tvstream)
adb shell am start -n com.example.tvstream/.MainActivity
```

The app was confirmed running:

```text
ResumedActivity: ActivityRecord{... u0 com.example.tvstream/.MainActivity t8}
Task ... A=10088:com.example.tvstream ... visible=true ... mode=fullscreen
processName=com.example.tvstream (pid 3949)
SurfaceFlinger layer: com.example.tvstream/com.example.tvstream.MainActivity#173 (output layer present)
```

No app crash was found in logcat; the process stayed alive. However, captured screenshots (via `adb exec-out screencap`) were near-black (`ffmpeg signalstats YAVG=16/255`, byte-identical across minutes), and the UI automator dump returned no node/text - which could mean a headless-framebuffer capture artifact or a genuinely unrendered UI. This model cannot view images to disambiguate the two. Because the host is CPU-limited (4 threads) and the cold boot was already very slow, the smoke test was **cancelled by the owner as failed/cancelled due to hardware requirements (slow CPU)**. The emulator, adb server, and Gradle daemon were stopped afterward and the machine was rebooted for a clean start.

What the smoke test did prove vs. did not prove:

| Check | Result |
|---|---|
| System image install (writable runtime root) | [pass] |
| AVD creation (tv1080p, android-36 android-tv x86_64) | [pass] |
| Emulator boots to `sys.boot_completed=1` (headless, KVM, swiftshader) | [pass] |
| APK installs on the TV image | [pass] |
| `MainActivity` is top resumed, visible fullscreen, process alive, SF output layer present, no crash | [pass] |
| On-screen UI / playback actually rendered and usable | [warn] not confirmed (headless capture black; smoke test cancelled due to slow CPU) |

The writable runtime SDK copy (`~/Android/Sdk`) and the AVD (`~/.android/avd/`) were kept in place for later discussion.

### 3.4 The "nix profile install" vs declarative config discussion

During this session the owner asked why not use `nix profile install` for the SDK tooling (this came up while diagnosing the `sdkmanager` root-resolution failure). The conclusion, recorded here because it is the policy behind the module:

- **Declarative NixOS config** (the module / `environment.systemPackages` / `home.packages`) is for anything a fresh boot (or a fresh machine built from the flake) should have. It is reproducible, reviewed, and rolled back with generations. This is why the toolchain lives in `common/rea-tools`.
- **`nix profile install`** is an imperative, per-user, mutable layer - fine for throwaway evaluation ("do I even want this?"), but it drifts, is invisible to the flake, and survives/competes with system generations in confusing ways. It was the exact source of the four ad-hoc entries this session removed.
- **`nix run`** is the no-commit evaluation path (try a tool without installing it).
- **home-manager `home.packages`** is the proper user-level declarative home in the workstation profile - still declarative, just scoped to the user rather than the system.

Rule of thumb: declarative for durable tooling, `nix run`/profile only to evaluate, then promote winners into the flake.

## 4. Diagnosis (or: What the Smoke Test Taught Us)

| Symptom | Root cause | Effect / fix |
|---|---|---|
| `sdkmanager` fails to install into seeded `~/Android/Sdk` ("SDK directory is not writable", resolves to store path) | `rea-sdk-init` seeds a symlink farm; `sdkmanager`/the store wrapper canonicalizes the SDK root through the `cmdline-tools` symlink and re-execs the store cmdline-tools, so the writable root is ignored | `sdkmanager` package installs (system images, emulator updates) cannot use the symlink farm. Workaround: a real writable copy of the SDK components and invoking the writable copy's cmdline-tools directly. The read-only store SDK remains correct for normal Gradle builds. |
| Emulator fails to start: `libX11.so.6` missing, then `libpulse.so.0` missing | Headless emulator/qemu binary needs X11 and PulseAudio client libs not present in the nix-ld library set on this host | Satisfied ad hoc via `LD_LIBRARY_PATH` to `nixpkgs#libx11` and `nixpkgs#libpulseaudio` for the smoke test; a durable fix would add them to `programs.nix-ld.libraries` (or a wrapper) in the android module |
| First rebuild failed with "Failed to install build-tools;34.0.0" into read-only store | AGP 8.7.3 defaults to build-tools 34.0.0; store SDK ships only 35.0.0 | Pin `buildToolsVersion = "35.0.0"` in `app/build.gradle.kts` |
| `sys.boot_completed=1` but `package`/`activity` services "not found" for a while | Cold boot on a 4-thread host; system_server still finalizing after the boot-completed flag | Wait/poll for the services explicitly before `pm`/`am` |
| Near-black screenshots, empty UI dump, but activity resumed + SF layer present | Unresolved from this session (headless capture artifact vs. unrendered UI); model cannot view images | Smoke test cancelled; needs a real visual check (or a different capture path) on capable hardware |

## 5. Solution Summary

| Artifact | State |
|---|---|
| `tv-stream-demo/local.properties` | points at store SDK |
| `tv-stream-demo/gradle.properties` | `aapt2FromMavenOverride` removed |
| `tv-stream-demo/app/build.gradle.kts` | `buildToolsVersion = "35.0.0"` pinned |
| `tv-stream-demo/README.md` | NixOS build notes rewritten for store SDK + nix-ld |
| Rebuilt APK (`app-debug.apk`, 20799697 bytes, 2026-12-21 19:57) | build-verified, badging-verified; runtime UI not confirmed |
| User nix profile | empty (binutils/jadx/jdk21_headless/patchelf removed) |
| Old imperative `~/Android/Sdk` | removed (a new writable runtime copy was later created for the smoke test and kept) |
| TV AVD `tv1080p` + writable runtime SDK copy | created/kept for later; smoke test cancelled |

## 6. Verification Status

| Check | Result |
|---|---|
| `local.properties` points at store SDK; no `aapt2FromMavenOverride` in `gradle.properties` | [pass] |
| `./gradlew clean assembleDebug` against store SDK, no override | [pass] (`BUILD SUCCESSFUL`, 36 tasks) |
| APK badging (package/version/sdk) | [pass] |
| `nix profile list` empty; java/gradle/jadx/aapt2 resolve to `/run/current-system/sw/bin/` | [pass] |
| Old imperative `~/Android/Sdk` removed; no stale project refs | [pass] (README mention is intentional `rea-sdk-init` doc) |
| APK installed + `MainActivity` resumed on TV AVD (android-36 android-tv x86_64) | [pass] (install + resumed activity + SF layer + no crash) |
| On-screen UI/playback visually correct | [warn] not confirmed; smoke test cancelled (slow CPU / headless capture ambiguity) |

## 7. Pending Actions / Open Questions

1. Confirm on-screen rendering on capable hardware (or a capture method that works reliably headless). The app process/layer was live but the framebuffer capture was ambiguous.
2. Decide the fate of `~/Android/Sdk` (writable runtime copy) and `~/.android/avd/tv1080p.avd` - kept for now per owner request.
3. Make `rea-sdk-init` / the android module honest about the writable-root requirement: `sdkmanager` package installs need a real writable copy (or the script must copy, not symlink, the cmdline-tools / avoid store-root canonicalization). Document or fix.
4. Consider adding `libX11` and `libpulseaudio` to `programs.nix-ld.libraries` (or wrapping the emulator) so headless emulator runs without ad-hoc `LD_LIBRARY_PATH`.
5. Re-add unblob per the TODO in `rea.nix` (Part 1, section 9).
6. Commit the staged nix-lab changes and the journal posts when the owner explicitly asks.

## 8. Recommendations

- Pin `buildToolsVersion` to a version that actually exists in the store SDK; AGP's default can drift ahead of what the derivation ships.
- Treat the store SDK as the build-time source of truth and a writable copy as runtime-only state (system images, AVDs). Do not point builds at the writable copy.
- Keep "declarative for durable tooling, `nix run`/profile only to evaluate, then promote winners" as the rule - it is the reason the ad-hoc profile drift existed at all.
- Validate emulator runtime deps (libX11, pulseaudio) declaratively in `common/rea-tools/android.nix` before relying on headless AVD smoke tests on NixOS.
- Do not claim a UI smoke test passed without a visual/rendering signal you can actually trust; record the ambiguity instead (this report does).

Generated with GPT-5.4 (medium reasoning) by OpenCode

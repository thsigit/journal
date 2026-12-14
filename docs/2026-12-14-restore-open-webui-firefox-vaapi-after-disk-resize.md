---
title: "Restore Open WebUI and replace Chrome with Firefox after disk resize (VA-API enabled)"
date: 2026-12-14
tags:
  - nixos
  - homelab
  - disk
  - firefox
  - chrome
  - open-webui
  - vaapi
  - thermals
---

# Restore Open WebUI and replace Chrome with Firefox after disk resize (VA-API enabled)

## 1. Objective

- Restore the services/packages temporarily removed during the 2026-12-12 disk-pressure session, now that `/` has more space after partition resize.
- Replace Google Chrome with a lighter browser choice (Firefox) and apply the Firefox-side equivalent of the earlier Chrome heat mitigation (VA-API video decode).
- Record what was changed, what was intentionally deferred, and verification notes.

## 2. Background

- Prior report: `docs/2026-12-12-node-upgrade-disk-pressure-nix-move-attempt.md`.
  - `nixos-26.05` nixpkgs bump brought `nodejs_22` to `v22.23.5` (npm `10.9.9`) on `#workstation` (`/srv/repo/nix-lab`, flake lock nixpkgs `1a679097240b`).
  - To survive builds on a nearly full `/` (`/dev/sda2`), three items were temporarily removed (commits in `nix-lab`): Copyparty (`1eae242`), Google Chrome (`141dbd5`), Open WebUI (`19902af`). The `/nix` bind-mount attempt to `/srv/nix` was reverted (`ad7c64c` / `fda5b04`).
- Disk resize (recorded in `~/Documents/homelab-host-profile.md`, 2026-12-14): `sda1` (`/srv`) 167.6G -> 127G (56G used, 48%); `sda2` (`/`) 69.8G -> 110.5G (57G used, 56%, ~47G free); `sda3` `/boot` unchanged. `/nix/store` remains on `sda2` (`/`).
- Live state before this session's changes: `node v22.23.5` / `npm 10.9.9`; `copyparty`/`google-chrome`/`open-webui` absent or inactive; `df` confirmed `/` 109G, 57G used, 47G avail.

## 3. Decisions

- **Scope:** restore Open WebUI and the browser now; defer Copyparty. Copyparty's earlier failure was `python3.13-pillow-jpls` test failures on the updated nixpkgs snapshot (not disk space), so it was not safe to blindly restore on the same lock.
- **Browser:** replace Chrome with Firefox (not a restore of Chrome).
  - Rationale: Chrome is a large proprietary blob and had already failed extracting on `/` with `ENOSPC` during the disk-pressure incident (it would likely fit now with 47G free, but remains the heavier option). Chromium is typically the heaviest NixOS closure (large source/build footprint; substitutes still large). Firefox is the lighter/cleaner fit here and needs no unfree predicate.
- **Open WebUI version:** keep nixpkgs `open-webui 0.12.2` as provided by the pinned `nixos-26.05` lock.
  - Context at decision time: latest upstream stable was `v0.14.0` (2026-12-07); `nixos-unstable` carried `0.13.4`. Upgrading would cost either an unstable/overlay pin (extra input/eval churn, possible dep mismatch, still not 0.14.0) or a source override/OCI rework (higher maintenance; OCI would diverge from `services.open-webui`). Upgrade deferred; state backup recommended before any future version bump (`/var/lib/open-webui`).
- **Target:** `nixosConfigurations.workstation` (`machines/portege-r30c`, flake `.#workstation`). Operator performed the rebuild/switch.

## 4. Work Performed

### 4.1 Restore Open WebUI (nixpkgs module, 0.12.2)

`nix-lab` commit `9fe151f` (`restore open-webui and replace chrome with firefox`):

- `ai-common/default.nix`: re-added `./open-webui.nix` to imports (module already present at `ai-common/open-webui.nix`; Caddy vhost `chat` -> `127.0.0.1:8081`, `OPENAI_API_BASE_URL=http://127.0.0.1:4000/v1`, starts after `litellm.service`).
- `flake.nix`: re-added `"open-webui"` to `nixpkgs.config.allowUnfreePredicate` (alongside `trilium-server`).
- `flake.lock`: retained the existing intentional nixpkgs bump to `nixos-26.05` `1a679097240bd2402722c2ee3340320ee9b770c5` (source of the Node 22.23.5 upgrade).

Evaluation (dirty tree) confirmed:

```text
nix eval --raw .#nixosConfigurations.workstation.config.services.open-webui.package.name
-> open-webui-0.12.2
nix eval .#nixosConfigurations.workstation.config.services.open-webui.enable
-> true
```

### 4.2 Replace Chrome with Firefox

`nix-lab` commit `9fe151f`:

- `profiles/workstation/packages.nix`: added `firefox`; did NOT restore `google-chrome` and did NOT re-add a `google-chrome` unfree predicate.

### 4.3 Firefox thermals / VA-API (hardware video decode)

The 2026-12-09 heat fix (`system/power.nix`, `powersave` governor + `balance_power` EPP + `thermald`) is system-wide and already applies to Firefox.

`about:support` (Firefox 161.0.1, NixOS, X11/XFCE, i5-6200U / Mesa Intel HD Graphics 520 SKL GT2, `iris`) showed WebRender/compositing active but hardware video decode blocklisted:

```text
HARDWARE_VIDEO_DECODING:
  default: available,
  env: blocklisted, Blocklisted by gfxInfo, Blocklisted; failure code FEATURE_FAILURE_VIDEO_DECODING_TEST_FAILED
  runtime: unavailable, Force disabled by gfxInfo, Blocklisted; failure code FEATURE_FAILURE_VIDEO_DECODING_TEST_FAILED
```

Relevant prefs were already set (`media.ffmpeg.vaapi.enabled = true`, `media.hardware-video-decoding.force-enabled = true`, `gfx.webrender.all = true`). `vainfo` was not installed and no `iHD`/`i965` VA-API driver was present under `/run/opengl-driver/lib/dri`, so VA-API decode could not be used.

`nix-lab` commit `7dc35fe` (`portege-r30c: enable VA-API for intel video decode`, machine-specific):

```nix
  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      intel-media-driver
    ];
  };

  environment.systemPackages = with pkgs; [
    libva-utils
  ];
```

Cost (nixpkgs, pinned lock; dry-run): 3 paths, **11.6 MiB download, 51.6 MiB unpacked** (`intel-gmmlib-22.10.0`, `intel-media-driver-26.1.6`, `libva-utils-2.23.0`). `libva-utils` is for `vainfo` verification only (no runtime perf effect). Expected benefit is lower CPU/heat and smoother playback during video decode (non-video/JS unaffected; WebRender already active).

## 5. Verification

- Pre-change live checks: `/` 109G size / 57G used / 47G avail (56%); node `v22.23.5`, npm `10.9.9`; `copyparty`/`google-chrome`/`open-webui` absent/inactive.
- Nix evaluation: `services.open-webui.enable = true`, package `open-webui-0.12.2`; `hardware.graphics.enable = true` for `.#workstation`.
- `nix-instantiate --parse machines/portege-r30c/default.nix` passed.
- Operator confirmed `nixos-rebuild switch --flake .#workstation` completed for both changes.

Post-switch checks to confirm on the running system:

```bash
vainfo | grep -E 'Driver version|H264|HEVC|VP9|AV1'
# Firefox about:support: HARDWARE_VIDEO_DECODING no longer blocklisted
# Firefox about:processes: identify any hot tab (equivalent of Chrome Shift+Esc)
systemctl status open-webui --no-pager
```

## 6. Remaining / Follow-ups

- **Copyparty still deferred.** It was removed for a `python3.13-pillow-jpls` test failure on the pinned nixpkgs rev (not disk). Revisit by re-adding `./copyparty.nix` in `common/storage/default.nix` and `copyparty` in `common/packages/default.nix` only after confirming the package builds on this lock (or after a nixpkgs bump that carries the fix).
- **Open WebUI upgrade deferred.** Current 0.12.2; latest upstream 0.14.0. Before any upgrade, back up `/var/lib/open-webui` (SQLite/data migrations on first upgraded boot).
- **VA-API confirmation.** After switch, verify `vainfo` reports the `iHD` driver and Firefox `about:support` shows hardware video decode available (not blocklisted). If decode remains blocklisted, check `LIBVA_DRIVER_NAME=iHD` / `MOZ_X11_EGL=1` and driver/codec support for the specific format.
- **Thermals.** System governor/EPP/thermald fix is active; use Firefox `about:processes` to catch a single hot tab/renderer. Re-sample with `/tmp/opencode/chrome-mon/monitor.sh 2 300` if heat recurs.
- **Disk hygiene.** `/` now has ~47G free but `/nix/store` still lives on `sda2`; keep periodic GC/generation pruning (`nix-collect-garbage -d` / keep generations deliberate) and review `flake.lock` bumps before large rebuilds.

## 7. Artifacts

| Artifact | Location / value |
|---|---|
| Prior report | `/srv/repo/nix-journal/docs/2026-12-12-node-upgrade-disk-pressure-nix-move-attempt.md` |
| Host profile (disk resize) | `/home/sigit/Documents/homelab-host-profile.md` (2026-12-14 snapshot) |
| nix-lab restore commit | `9fe151f` `restore open-webui and replace chrome with firefox` |
| nix-lab VA-API commit | `7dc35fe` `portege-r30c: enable VA-API for intel video decode` |
| nixpkgs pin (lock) | `1a679097240bd2402722c2ee3340320ee9b770c5` (`nixos-26.05`) |
| Open WebUI (nixpkgs) | `open-webui-0.12.2` (service enabled, `chat` vhost -> 8081) |
| VA-API packages | `intel-media-driver-26.1.6`, `intel-gmmlib-22.10.0`, `libva-utils-2.23.0` (11.6 MiB / 51.6 MiB) |
| Rebuild target | `sudo nixos-rebuild switch --flake /srv/repo/nix-lab#workstation` (executed by operator) |

Generated with Big Pickle by OpenCode

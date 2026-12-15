---
title: "KDE Plasma 6 Performance Optimisation: KWin Effects, Splash, Session, and Discover Notifier"
date: 2026-12-15
tags:
  - nixos
  - homelab
  - workstation
  - kde
  - plasma
  - wayland
  - performance
  - kwin
  - ksplash
  - discover
  - autostart
  - deskflow
nav:
  series: "Switch workstation desktop from XFCE to KDE Plasma 6"
  part: 3
  prev:
    title: "KDE Plasma 6 Catppuccin Theme, Deskflow Clipboard, and SDDM QML Dependencies"
    slug: 2026-12-14-kde-plasma-6-catppuccin-theme-deskflow-sddm
---

# KDE Plasma 6 Performance Optimisation: KWin Effects, Splash, Session, and Discover Notifier

## 1. Objective

- Optimise KDE Plasma 6 performance and startup behaviour on the `#workstation` profile (Toshiba Portege R30-C, Intel i5-6200U, HD Graphics 520), continuing the migration documented in Part 1 (`2026-12-14-switch-workstation-desktop-xfce-to-kde-plasma.md`) and Part 2 (`2026-12-14-kde-plasma-6-catppuccin-theme-deskflow-sddm.md`).
- Apply changes declaratively in `nix-lab` (plus one dotfiles autostart mask), one stage at a time, with the operator running every `nixos-rebuild switch`. No commits in this session.
- Verify live after each stage: KWin effects/animation settings, splash screen, session restore behaviour, Discover notifier, Deskflow input/clipboard, SDDM Astronaut greeter, fresh-boot `systemd-analyze` time, and idle CPU.

## 2. Background

- Part 1 switched `#workstation` from XFCE4 to KDE Plasma 6 (Wayland default, `plasmax11` fallback, SDDM), resolved the power-profiles-daemon conflict in `system/power.nix`, and trimmed PIM/Akonadi, Orca, and Baloo indexing (`baloofilerc` via home-manager `xdg.configFile`, `force = true`).
- Part 2 wired the Catppuccin Frappe Blue desktop theme and the SDDM Astronaut greeter (with `qt6.qtmultimedia` in `sddm.extraPackages`), and fixed Deskflow clipboard by overriding `libportal` to 0.11.0 in `profiles/workstation/packages.nix`. The Catppuccin look-and-feel was applied to the live session (`plasma-apply-lookandfeel`), which matters below.
- Plasma version on this system: 6.6.6. Live config ownership at session start: `~/.config/kwinrc`, `~/.config/kdeglobals`, and `~/.config/ksmserverrc` are regular files rewritten by KWin, theme application, and ksmserver respectively; `~/.config/baloofilerc` is a home-manager store symlink. `~/.config/ksplashrc` did not exist. Dotfiles are out-of-store symlinks into `/srv/repo/dotfiles`, and `~/.config/autostart` resolves (through the home-manager store tree) to `/srv/repo/dotfiles/.config/autostart`.

## 3. Decisions

- **Delivery mechanism (revised from the plan):** system defaults via `environment.etc."xdg/<file>"` instead of whole-file home-manager symlinks for `kwinrc`/`kdeglobals`/`ksmserverrc`. Rationale: KSharedConfig merges `$XDG_CONFIG_DIRS` under `~/.config` per key, and `/etc/xdg` is present in `kwin_wayland`'s `XDG_CONFIG_DIRS` (verified in `/proc/<kwin>/environ`). All target keys were absent from the live user files, so system defaults take effect without overwriting KWin-owned sections (`[Desktops]`, `[Tiling]`, `[Xwayland]`, Aurorae decoration), without wiping the Catppuccin colour scheme in user `kdeglobals`, and without fighting KConfig rename-on-save. Trade-off, recorded: a future GUI toggle writes the key into the user file, which then shadows the system default.
- **KWin effects:** `kwinrc [Plugins] blurEnabled=false`. There is no Background Contrast effect in Plasma 6.6.6 (all 47 shipped effect metadata files enumerated; no `contrast` plugin exists), so no `contrastEnabled` key was added. Window open/close and other animations are made instant via the global factor instead of disabling individual effects: `kdeglobals [KDE] AnimationDurationFactor=0` (Double, min 0, default 1, per `kwin.kcfg`; libkwin reads it from `kdeglobals`).
- **Splash screen:** `ksplashrc [KSplash] Theme=None` with explicit `Engine=none` (the KConfigXT default derives `none` from `Theme=None`; both keys are written because startplasma also reads `Engine` directly). The system-default entry alone was **not sufficient**: applying the Catppuccin look-and-feel had written `~/.config/kdedefaults/ksplashrc` (`Theme=Catppuccin-Frappe-Blue`, `Engine=KSplashQML`), and `kdedefaults` precedes `/etc/xdg` in `XDG_CONFIG_DIRS`. Fix: an additional home-manager-managed user `ksplashrc` (`force = true`), which outranks `kdedefaults`. The `/etc/xdg/ksplashrc` entry is retained as fallback. Caveat: changing the splash theme in System Settings or re-applying a look-and-feel can replace that symlink; the next rebuild (`force = true`) restores it.
- **Session management:** `ksmserverrc [General] loginMode=emptySession` (enum from `SMServerSettings::LoginModeType`: `restorePreviousLogout` / `restoreSavedSession` / `emptySession`), delivered via `environment.etc`. Start with an empty session instead of restoring previous applications.
- **DiscoverNotifier:** mask its autostart with a user-level `Hidden=true` entry of the same desktop-file name in dotfiles autostart, rather than removing the Discover package. This nixpkgs' Plasma 6 module has no `excludePackages` option (eval shows only `enable`, `enableQt5Integration`, `notoPackage`), and a `discoverrc` notification-interval setting would still spawn the notifier and its PackageKit/Flatpak backends. The mask stops autostart polling; Discover remains installed and manually launchable.
- **Deskflow duplicate unit (Stage 4):** test-first, remove nothing. The failed transient unit `app-org.deskflow.deskflow@<hash>.service` (exit 5/NOTINSTALLED at logout) was not observed after `emptySession` took effect. Two candidate removals were evaluated and rejected for now: removing the packaged application launcher (`org.deskflow.deskflow.desktop`) keeps the autostart launch path but needs a Deskflow rebuild and loses the Kickoff entry; removing the autostart entry needs no rebuild but removes the only login launch path for Deskflow (verified: no unit file, no system autostart entry, nothing in `Deskflow.conf` recreates it), so the client would not start at login at all. The package-launcher removal edit was reverted before ever being switched.

## 4. Work Performed

All stages were edited and verified by parse/eval only; every switch and relogin was operator-run. Stages landed in order 1, 2 (with splash fix), 3, 4-audit.

### 4.1 Stage 1: KWin effects and animation duration (`nix-lab`)

In `profiles/workstation/kde.nix`, added an `environment.etc` block (final lines 74-90; Stage 1 was lines 74-80 at the time):

```nix
environment.etc = {
  "xdg/kwinrc".text = lib.generators.toINI { } {
    Plugins.blurEnabled = false;
  };
  "xdg/kdeglobals".text = lib.generators.toINI { } {
    KDE.AnimationDurationFactor = 0;
  };
};
```

Eval rendered `kwinrc` as `[Plugins]\nblurEnabled=false` and `kdeglobals` as `[KDE]\nAnimationDurationFactor=0`; toplevel drvPath `/nix/store/npqiki3872bl23vkm06whdkk73mkpd6l-nixos-system-homelab-26.05.20261209.1a67909.drv`. Operator switched (system `/nix/store/9m1kw9xn7mvjdd8i9s21qcc61ws57402-nixos-system-homelab-26.05.20261209.1a67909`) and relogged in; merged reads confirmed `blurEnabled=false`, `AnimationDurationFactor=0`, with `/etc/xdg/kwinrc` and `/etc/xdg/kdeglobals` present and the Catppuccin theme intact.

### 4.2 Stage 2: splash screen and session management (`nix-lab`)

Added to the same `environment.etc` block:

```nix
"xdg/ksplashrc".text = lib.generators.toINI { } {
  KSplash = {
    Theme = "None";
    Engine = "none";
  };
};
"xdg/ksmserverrc".text = lib.generators.toINI { } {
  General.loginMode = "emptySession";
};
```

After switch and relogin, `loginMode` read `emptySession` (worked), but splash read `Catppuccin-Frappe-Blue` / `KSplashQML`. Diagnosis: no user `ksplashrc` existed; the values came from `~/.config/kdedefaults/ksplashrc` (written by the Part 2 look-and-feel apply), which outranks `/etc/xdg`. Sibling kdedefaults files (`kwinrc` Aurorae decoration only, `kdeglobals` colour scheme only) contain no Stage 1 keys, so Stage 1 was unaffected.

Fix (kept the `environment.etc` entry as fallback): added a home-manager-managed user `ksplashrc` beside `baloofilerc` in `kde.nix` (lines 63-71):

```nix
xdg.configFile."ksplashrc" = {
  force = true;
  text = lib.generators.toINI { } {
    KSplash = {
      Theme = "None";
      Engine = "none";
    };
  };
};
```

Operator switched (drvPath `/nix/store/irmxfxr3avxc0anxck81k8qjaqbhi6ia-nixos-system-homelab-26.05.20261209.1a67909.drv`) and relogged in; merged reads then returned `None` / `none` / `emptySession`, and `~/.config/ksplashrc` was the home-manager symlink. Current system: `/nix/store/w1izp9571nrjq6jffa6xk30yycg2brvx-nixos-system-homelab-26.05.20261209.1a67909`.

### 4.3 Stage 3: DiscoverNotifier autostart mask (dotfiles)

New file `/srv/repo/dotfiles/.config/autostart/org.kde.discover.notifier.desktop`:

```ini
[Desktop Entry]
Type=Application
Name=Discover
Hidden=true
```

The symlink chain `~/.config/autostart` -> home-manager store tree -> `hm_autostart` -> `/srv/repo/dotfiles/.config/autostart` was verified before writing (same inode for `Deskflow.desktop`), so the mask was live immediately and takes effect at login. No rebuild involved. Post-relogin and post-reboot unit lists show no `discover.notifier` autostart unit (a manually launched Discover appears as `app-org.kde.discover@...` only while running). The file is untracked in the dotfiles repo; nothing committed.

### 4.4 Stage 4: autostart/service audit and Deskflow duplicate investigation

Audit (read-only):

- `~/.config/autostart` now holds exactly `Deskflow.desktop` (healthy autostart instance, absolute `Exec=/run/current-system/sw/bin/deskflow`) and the Stage 3 Discover mask. The Part 1 dead xrandr entry is long gone. No KDE Connect installed or running.
- User services are the standard Plasma core set (kwin_wayland, plasmashell, kded6, ksmserver, kactivitymanagerd, powerdevil, polkit-agent, kaccess, gmenudbusmenuproxy, xembedsniproxy, portals, PipeWire/WirePlumber, dconf, dbus-broker) plus `kunifiedpush-distributor`, `geoclue-agent`, and `obex`, which are standard and were left alone. Zero failed units at audit time and after reboot.

Duplicate Deskflow unit investigation:

- Journal shows `app-org.deskflow.deskflow@c98aaf4b1ecd49f585b94bacc46c3caa.service` exiting `status=5/NOTINSTALLED` at 2026-12-15 08:28:38 and `app-org.deskflow.deskflow@f3b512235dae4afaa66707f280f19d40.service` identically at 09:13:23, both during logout teardown roughly 15-20s after the healthy autostart instance stopped. Both predate `emptySession` taking effect (~09:23 switch). No occurrence has been observed in any login since, including the post-reboot session.
- No D-Bus service file for `org.deskflow.deskflow` exists; the ID comes from Deskflow's shipped application desktop file (`Exec=deskflow`, bare name). A launch by that desktop ID alongside the running autostart instance is refused by Deskflow's single-instance IPC (see the 07:55 `core ipc client failed to connect` journal lines) and exits 5. The recurring `Failed to register with host portal ... Connection already associated with an application ID` warning appears on every Deskflow start regardless; it is benign.
- A package-launcher removal (`postInstall` deleting `org.deskflow.deskflow.desktop`, keeping the libportal 0.11 override) was implemented and eval-verified (new Deskflow drv containing the `rm` and the libportal-0.11.0 inputs), then **reverted unswitched** in favour of test-first. Deskflow evals back to `/nix/store/gzrrrgrz5zvczisd5qcq0lc1bcg771h3-deskflow-1.27.0`. The autostart-removal alternative was rejected: `~/.config/autostart/Deskflow.desktop` is the only login launch path (no unit file, no system autostart entry, no self-recreation from `Deskflow.conf`), so removing it would leave the client unstarted at login.
- Operator logout test after `emptySession`: clean (no failure, no `app-org.deskflow` journal lines). Conclusion: the duplicate was the session-restore path launching Deskflow by desktop ID in parallel with autostart; Stage 2 removed that path. No further action taken.

## 5. Verification

| Area | Check | Result |
|---|---|---|
| Stage 1 eval | `nix-instantiate --parse` + `nix eval` rendered `xdg/kwinrc`, `xdg/kdeglobals`, toplevel drvPath | Pass |
| Stage 1 live | Operator switch + relogin; merged `kreadconfig6` reads; Catppuccin intact | Pass: `false` / `0` |
| Stage 2 eval | Parse + rendered `xdg/ksplashrc`, `xdg/ksmserverrc`, HM `ksplashrc` text/`force` | Pass |
| Stage 2 live (first attempt) | Merged splash/session reads after relogin | Partial: `emptySession` pass; splash still `Catppuccin-Frappe-Blue`/`KSplashQML` from `kdedefaults` shadow |
| Stage 2 live (fix) | Merged reads after second switch + relogin | Pass: `None` / `none` / `emptySession`; `~/.config/ksplashrc` is the HM symlink |
| Stage 3 | Post-relogin and post-reboot `--user` unit lists | Pass: no `discover.notifier` autostart unit; manual Discover still launches (used to inspect fwupd updates) |
| Stage 4 audit | Autostart listing, `--user` service list, failed units | Pass: Deskflow autostart only (plus Stage 3 mask); standard Plasma set; 0 failed units |
| Deskflow duplicate | Journal history + operator logout test | Pass: last failure 09:13:23 (pre-`emptySession`); none since, including post-reboot |
| Deskflow live | Post-reboot autostart unit + TCP state | Pass: `app-Deskflow@autostart.service` running; `deskflow-core` ESTABLISHED to `192.168.1.105:24800`. Clipboard/input in operator use throughout |
| SDDM greeter | `journalctl -u display-manager` on 2026-12-15 | Pass: Astronaut theme (`Themes/astronaut.conf`) loading, greeter sessions starting successfully (09:13, 09:18); no `Fallback to embedded theme` / QtMultimedia errors today |
| Boot time | `systemd-analyze`, pre-change boot vs fresh post-change boot | Improved: total 42.242s -> 40.993s; userspace 18.096s -> 16.840s; graphical.target 18.089s -> 16.837s. Firmware (7.907s) + loader (11.408s) unchanged and dominant |
| Idle CPU | `top -b -n 2 -d 5` second sample after ~60s at desktop (operator) | Idle: sampled processes all 0.0% CPU. Capture was tail-truncated (lowest-CPU tail of the sorted list); load-average header not captured |
| Regression guards (each stage) | Eval `defaultSession`, SDDM theme/extraPackages, Deskflow store path, baloofilerc, PIM/Orca, PPD/governor | Pass at every stage: `plasma`, `sddm-astronaut-theme` + qtmultimedia, gzrrrgrz... deskflow, baloofilerc unchanged, PIM/Orca false, PPD true + governor null |

Boot figures, pre-change (captured 2026-12-15 before Stage 1 switch, still the running boot at that time): firmware 7.947s + loader 11.406s + kernel 0.836s + initrd 3.954s + userspace 18.096s = 42.242s. Post-change fresh boot: 7.907s + 11.408s + 0.818s + 4.018s + 16.840s = 40.993s. The ~1.25s userspace improvement matches the expected contribution of faster session startup (no splash, no session restore, no Discover notifier polling); firmware/loader time is untouched by any desktop change.

## 6. Remaining / Follow-ups

- **fwupd Secure Boot updates (deferred by operator):** a manual Discover launch surfaced three fwupd/LVFS Secure Boot database updates, unrelated to this optimisation and not applied: Microsoft KEK CA 2011 -> 2023, Microsoft UEFI CA 2011 -> 2023, Microsoft UEFI dbx 20230501 -> 20260402 (all High urgency; KEK signed by Toshiba Platform Root 2012; this host's dbx is from 2023-05-01). fwupd is active on the host (`fwupdmgr security` available, HSI:0 on this hardware). To be discussed separately; note dbx is one-way and survives NixOS rollback (NVRAM).
- **Commits:** `nix-lab` changes (Part 2 + Part 3 stacked in `profiles/workstation/kde.nix`; Part 2 in `profiles/workstation/packages.nix`) and the dotfiles autostart mask (untracked) are uncommitted. Commit/push only on explicit request.
- **Splash symlink caveat:** re-applying a look-and-feel or changing the splash theme in System Settings writes splash config and can replace the home-manager `ksplashrc` symlink; the next rebuild (`force = true`) restores `Theme=None`. The `/etc/xdg/ksplashrc` fallback remains in place regardless.
- **System-default shadowing:** `environment.etc` defaults apply only where the user files lack the key. A GUI toggle (e.g. re-enabling Blur in System Settings) writes the user `kwinrc` and shadows the default until the key is removed. This is intentional (GUI remains authoritative) but worth knowing when interpreting `kreadconfig6` output.
- **Optional service trims not taken:** `kunifiedpush-distributor`, `geoclue-agent`, `obex` remain running; each is standard Plasma infrastructure and removing any of them is a use-case decision, not a performance necessity at 0.0% idle CPU.
- **Unrelated observed noise:** one `SDDM::Auth::ERROR_INTERNAL "Process crashed"` at 2026-12-15 00:32 (before this session's work; greeter logins succeeded all day afterwards), and a drkonqi-coredump-launcher crash loop during the 08:28 and 09:13 logouts (Qt xcb plugin without display during teardown). Neither recurred in the post-reboot session checks; left as observations only.
- **Deskflow portal warning:** `Failed to register with host portal ... Connection already associated with an application ID` restarts with every Deskflow launch. Benign, pre-existing, unrelated to the duplicate-unit noise fixed by Stage 2.

## 7. Artifacts

| Artifact | Location / value |
|---|---|
| Prior reports (Parts 1-2) | `/srv/repo/nix-journal/docs/2026-12-14-switch-workstation-desktop-xfce-to-kde-plasma.md`, `/srv/repo/nix-journal/docs/2026-12-14-kde-plasma-6-catppuccin-theme-deskflow-sddm.md` |
| Stage 1+2 system defaults | `/srv/repo/nix-lab/profiles/workstation/kde.nix` lines 74-90 (`environment.etc`: `xdg/kwinrc` 75-77, `xdg/kdeglobals` 78-80, `xdg/ksplashrc` 81-86, `xdg/ksmserverrc` 87-89) |
| Splash user-file fix | `/srv/repo/nix-lab/profiles/workstation/kde.nix` lines 63-71 (HM `xdg.configFile."ksplashrc"`, `force = true`) |
| Discover mask | `/srv/repo/dotfiles/.config/autostart/org.kde.discover.notifier.desktop` (`Hidden=true`, untracked) |
| Deskflow override (unchanged by Part 3) | `/srv/repo/nix-lab/profiles/workstation/packages.nix` lines 5-18; store path `/nix/store/gzrrrgrz5zvczisd5qcq0lc1bcg771h3-deskflow-1.27.0` |
| kdedefaults shadow source | `~/.config/kdedefaults/ksplashrc` (`Theme=Catppuccin-Frappe-Blue`, from Part 2 look-and-feel apply, 2026-12-14) |
| Stage 1 system / drvPath | `/nix/store/9m1kw9xn7mvjdd8i9s21qcc61ws57402-nixos-system-homelab-26.05.20261209.1a67909` / `npqiki3872bl23vkm06whdkk73mkpd6l-...drv` |
| Stage 2 drvPath / fix drvPath | `0b4vqa0ydgq0lby4gn1gy1zc0ykcqy9k-...drv` / `irmxfxr3avxc0anxck81k8qjaqbhi6ia-...drv` |
| Current system | `/nix/store/w1izp9571nrjq6jffa6xk30yycg2brvx-nixos-system-homelab-26.05.20261209.1a67909` |
| Boot time (before -> after) | 42.242s (userspace 18.096s) -> 40.993s (userspace 16.840s); graphical 18.089s -> 16.837s |
| Duplicate Deskflow failures | `app-org.deskflow.deskflow@c98aaf4b...` 2026-12-15 08:28:38, `@f3b51223...` 09:13:23, both exit 5/NOTINSTALLED at logout; none after `emptySession` |
| Rebuild target | `sudo nixos-rebuild switch --flake /srv/repo/nix-lab#workstation` (operator-run) |

Generated with Muse Ember 1.1 Free by OpenCode

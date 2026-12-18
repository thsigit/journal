---
title: "KDE Plasma 6 Catppuccin Theme and SDDM QML Dependencies"
date: 2026-12-14
tags:
  - nixos
  - homelab
  - workstation
  - kde
  - plasma
  - wayland
  - sddm
  - catppuccin
  - theme
  - qtmultimedia
nav:
  series: "Switch workstation desktop from XFCE to KDE Plasma 6"
  part: 2
  prev:
    title: "Switch workstation desktop from XFCE to KDE Plasma 6 (Wayland default)"
    slug: 2026-12-14-switch-workstation-desktop-xfce-to-kde-plasma
  next:
    title: "KDE Plasma 6 Performance Optimisation: KWin Effects, Splash, Session, and Discover Notifier"
    slug: 2026-12-15-kde-plasma-6-performance-optimisation
---

# KDE Plasma 6 Catppuccin Theme and SDDM QML Dependencies

## 1. Objective

- Continue the `#workstation` KDE Plasma 6 migration documented in Part 1 (`2026-12-14-switch-workstation-desktop-xfce-to-kde-plasma.md`) with a curated visual theme (Catppuccin for the desktop, Astronaut for SDDM), and resolve the SDDM Astronaut greeter's `QtMultimedia` load failure.
- The Deskflow clipboard regression under Wayland and its libportal fix are covered separately in `2026-12-18-deskflow-clipboard-libportal-override-empirical-test.md` (part 2 of "Clipboard on the NixOS workstation").
- Record what was changed in `nix-lab`, what was verified by eval/build, and what remains operator-live (rebuild/relogin) verification. No commits for these follow-ups at time of writing.

## 2. Background

- Part 1 switched `#workstation` from XFCE4 to KDE Plasma 6 (Wayland default, X11 fallback, SDDM KWin greeter), resolved the power-profiles-daemon conflict, and trimmed PIM/Orca/Baloo. The live session was confirmed Wayland (`Desktop=KDE`, `Type=wayland`, `kwin_wayland` + `plasmashell 6.6.6`), with Deskflow connected to `192.168.1.105:24800` but clipboard suspected broken.
- `nixpkgs` pin in `flake.lock`: `nixos-26.05` `1a679097240bd2402722c2ee3340320ee9b770c5`.
- SDDM greeter theme default after Part 1: `breeze` (`DisplayServer=wayland`, `ThemeDir=/run/current-system/sw/share/sddm/themes`). Desktop visuals remained stock Breeze/`Bibata-Modern-Ice`/`breeze_cursors`.

## 3. Decisions

- **Desktop theme:** Catppuccin Frappe Blue. `catppuccin-kde 0.2.6` look-and-feel `Catppuccin-Frappe-Blue`, `catppuccin-gtk 1.0.3` theme `catppuccin-frappe-blue-standard`, `catppuccin-kvantum` style `catppuccin-frappe-blue`, cursor `catppuccin-cursors 2.0.0-frappeBlue` (installed dir `catppuccin-frappe-blue-cursors`). Global Plasma theme remains operator-applied via `plasma-apply-lookandfeel -a Catppuccin-Frappe-Blue` because `profiles/workstation/home.nix` intentionally leaves KDE GUI state user-owned (not pinned by home-manager).
- **SDDM theme:** Astronaut. Package `pkgs.sddm-astronaut 0-unstable-2026-05-12` exposes theme dir `sddm-astronaut-theme`; configured as `services.displayManager.sddm.theme = "sddm-astronaut-theme"`. Theme package is installed via `environment.systemPackages` because SDDM `ThemeDir` points at `/run/current-system/sw/share/sddm/themes`.
- **SDDM QML dependencies:** Provide Qt6 QML modules to the greeter wrapper via `services.displayManager.sddm.extraPackages` (not `environment.systemPackages`), because the greeter runs as the `sddm` user with a wrapped QML import path.

## 4. Work Performed

### 4.1 Catppuccin + Astronaut theme wiring (nix-lab)

In `profiles/workstation/kde.nix`:

- Added let-bound identifiers:
  - `cursorTheme = "catppuccin-frappe-blue-cursors"` (line 17)
  - `sddmTheme = pkgs.sddm-astronaut` (line 18)
- SDDM block (lines 28-32): `theme = "sddm-astronaut-theme"` and `extraPackages = [ pkgs.qt6.qtmultimedia ]` (see 4.2).
- `environment.sessionVariables.XCURSOR_THEME = cursorTheme` (replacing `Bibata-Modern-Ice`).
- `environment.systemPackages` extended with `catppuccin-gtk`, `catppuccin-kde`, `catppuccin-kvantum`, `catppuccin-cursors.frappeBlue`, `sddmTheme` (lines 70-79). `bibata-cursors`, `vimix-icon-theme`, `wl-clipboard` retained.

In dotfiles (home-manager symlinks):

- `.config/gtk-3.0/settings.ini`: `gtk-theme-name=catppuccin-frappe-blue-standard`; `gtk-cursor-theme-name=catppuccin-frappe-blue-cursors` (case-corrected to match the installed lowercase directory).
- `.config/gtk-3.0/colors.css`: Catppuccin Frappe palette (pre-existing live-state change; left as-is).

Eval verification (dirty tree):

```text
nix-instantiate --parse profiles/workstation/kde.nix
nix eval --raw .#nixosConfigurations.workstation.config.services.displayManager.sddm.theme
-> sddm-astronaut-theme
nix eval --raw .#nixosConfigurations.workstation.config.environment.sessionVariables.XCURSOR_THEME
-> catppuccin-frappe-blue-cursors
```

System packages include `catppuccin-cursors-2.0.0-frappeBlue`, `kde-0.2.6`, `catppuccin-gtk-1.0.3`, `catppuccin-kvantum`, `sddm-astronaut-0-unstable-2026-05-12`.

### 4.2 SDDM Astronaut greeter: QtMultimedia missing from wrapper

**Symptom:** After switching to `sddm-astronaut-theme`, the login screen fell back to the embedded theme. Journal (2026-12-14 23:35:12-13):

```text
sddm-greeter-qt6[44594]: Loading file:///run/current-system/sw/share/sddm/themes/sddm-astronaut-theme/Main.qml...
sddm-greeter-qt6[44594]: file:///run/current-system/sw/share/sddm/themes/sddm-astronaut-theme/Main.qml:10:1: module "QtMultimedia" is not installed
sddm-greeter-qt6[44594]: Fallback to embedded theme
```

**Diagnosis:**

- Astronaut theme path: `/nix/store/whr2sy0awafddcw4jb7839f1x0f49fij-sddm-astronaut-0-unstable-2026-05-12/share/sddm/themes/sddm-astronaut-theme`
- `Main.qml:10` imports `QtMultimedia` (for video background). Other imports (`QtQuick`, `QtQuick.Controls`, `QtQuick.Layouts`, `QtQuick.Effects`, `QtQuick.VirtualKeyboard`, `SddmComponents`) are already satisfied by the SDDM/Plasma greeter environment.
- The NixOS SDDM module (`nixos/modules/services/display-managers/sddm.nix`) builds a wrapped greeter (`sddm-wrapped`) whose `extraPackages` become buildInputs; `wrapQtAppsHook` then sets `NIXPKGS_QT6_QML_IMPORT_PATH` and `QT_PLUGIN_PATH` from those inputs. Installing the theme package in `environment.systemPackages` makes the theme files visible at `ThemeDir`, but does not add QML modules to the greeter's import path.
- `pkgs.qt6.qtmultimedia 6.11.3` (`/nix/store/38qga58ag85cjwilld09slf4qnn4q8s5-qtmultimedia-6.11.3`) provides `lib/qt-6/qml/QtMultimedia` and `lib/qt-6/plugins`.

**Fix:** In `profiles/workstation/kde.nix` SDDM block:

```nix
sddm = {
  enable = true;
  theme = "sddm-astronaut-theme";
  extraPackages = [ pkgs.qt6.qtmultimedia ];
};
```

**Verification:**

- `nix-instantiate --parse profiles/workstation/kde.nix` passes.
- `services.displayManager.sddm.extraPackages` eval includes `/nix/store/38qga58ag85cjwilld09slf4qnn4q8s5-qtmultimedia-6.11.3` alongside the Plasma defaults (`breeze-icons`, `kirigami-wrapped`, `libplasma`, `plasma5support`, `qtsvg`, `qtvirtualkeyboard`).
- Building `environment.systemPackages` produces the updated SDDM wrapper; `strings` on `sddm-greeter-qt6` shows `NIXPKGS_QT6_QML_IMPORT_PATH` prefixes including `/nix/store/38qga58ag85cjwilld09slf4qnn4q8s5-qtmultimedia-6.11.3/lib/qt-6/qml` and `QT_PLUGIN_PATH` including its `lib/qt-6/plugins`.
- Live SDDM verification pending operator rebuild + logout (see Section 5). The config/build change is in place; the running greeter has not yet been re-tested after the fix.

## 5. Verification

| Area | Check | Result |
|---|---|---|
| Theme eval | `nix-instantiate --parse` + `nix eval` for `sddm.theme`, `XCURSOR_THEME`, system packages | Pass; `sddm-astronaut-theme`, `catppuccin-frappe-blue-cursors`, Catppuccin/Astronaut packages present |
| Catppuccin live | Operator applied look-and-feel | Pass; desktop theme confirmed working |
| SDDM Astronaut build | `extraPackages` eval + wrapper `strings` for `NIXPKGS_QT6_QML_IMPORT_PATH` | Pass; wrapper includes QtMultimedia QML/plugin paths |
| SDDM Astronaut live | Operator rebuild + logout to greeter | Pending; previous greeter fell back to embedded theme with `module "QtMultimedia" is not installed` |

## 6. Remaining / Follow-ups

- **SDDM live test:** `sudo nixos-rebuild switch --flake /srv/repo/nix-lab#workstation`, then log out. Confirm the Astronaut greeter loads (no `Fallback to embedded theme` in `journalctl -u display-manager` / `sddm-greeter-qt6` logs) and the video/image background renders. If a different QML module is missing next, add it to `services.displayManager.sddm.extraPackages` the same way (do not rely on `environment.systemPackages` for greeter imports).
- **Deskflow upstream:** Tracked in `2026-12-18-deskflow-clipboard-libportal-override-empirical-test.md` (part 2 of "Clipboard on the NixOS workstation"). The libportal 0.11 override is a local pin; remove it once nixpkgs ships `libportal >= 0.10` in the pinned `nixos-26.05` (or after a nixpkgs bump).
- **Commits:** `nix-lab` (`profiles/workstation/kde.nix`, `profiles/workstation/packages.nix`) and dotfiles (`.config/gtk-3.0/settings.ini`, `.config/gtk-3.0/colors.css`) changes for this part are uncommitted at time of writing. Commit/push only on explicit request.
- **Aurora/SDDM login page (future):** Deskflow at the SDDM login screen remains infeasible with the current Wayland greeter (would require a custom X11 greeter + privileged service). Not pursued.

## 7. Artifacts

| Artifact | Location / value |
|---|---|
| Prior report (Part 1) | `/srv/repo/nix-journal/docs/2026-12-14-switch-workstation-desktop-xfce-to-kde-plasma.md` |
| nix-lab theme/SDDM config | `/srv/repo/nix-lab/profiles/workstation/kde.nix` (lines 17-18, 28-32, 70-79) |
| Dotfiles GTK settings | `/srv/repo/dotfiles/.config/gtk-3.0/settings.ini` |
| Astronaut theme store path | `/nix/store/whr2sy0awafddcw4jb7839f1x0f49fij-sddm-astronaut-0-unstable-2026-05-12/share/sddm/themes/sddm-astronaut-theme` |
| QtMultimedia store path | `/nix/store/38qga58ag85cjwilld09slf4qnn4q8s5-qtmultimedia-6.11.3` |
| Deskflow clipboard override | see `2026-12-18-deskflow-clipboard-libportal-override-empirical-test.md` |
| SDDM error (journal) | `module "QtMultimedia" is not installed` at `Main.qml:10`, then `Fallback to embedded theme` (2026-12-14 23:35:13) |
| Rebuild target | `sudo nixos-rebuild switch --flake /srv/repo/nix-lab#workstation` (operator-run) |

Generated with Kenari Free by Kenari
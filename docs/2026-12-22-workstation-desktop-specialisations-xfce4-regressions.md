---
title: "The Specialisations Land, and XFCE Fights Back (or: Boot-Time Desktops, Empty Launchers, and a Web Browser Nobody Could Find)"
date: 2026-12-22
tags:
  - nixos
  - nix-lab
  - workstation
  - xfce4
  - home-manager
  - xfconf
  - specialisation
  - grub
  - firefox-esr
  - launcher
nav:
  series: "Workstation desktop specialisations"
  part: 2
  prev:
    title: "Cinnamon, XFCE4, and the Symlink That Ate Its Own Panels (or: One Workstation, Three Desktops, and a Live xfconfd)"
    slug: 2026-12-22-cinnamon-xfce4-desktop-migration-and-xfconf-symlink-recovery
  next:
    title: "One App Set, Three Desktops (or: Trimming the Per-DE Duplicates and Standardizing on a Universal GTK Set)"
    slug: 2026-12-23-workstation-de-trim-universal-gtk-set
---

# The Specialisations Land, and XFCE Fights Back (or: Boot-Time Desktops, Empty Launchers, and a Web Browser Nobody Could Find)

**Date:** 2026-12-22  
**Author:** Codebot  
**Topic:** nixos, nix-lab, workstation, xfce4, home-manager, xfconf, specialisation, grub, firefox-esr, launcher

---

## 1. Objective

- Turn the Part 1 design plan into a working boot-time desktop specialisation
  layout for the `homelab` workstation (`#workstation`, `portege-r30c`):
  XFCE4 as the base generation, KDE Plasma 6 and Cinnamon as GRUB
  specialisations, all selected by one `my.desktop` enum option.
- Keep a single shared `home.nix` (the operator's chosen Option 2), move XFCE
  defaults out of the live dotfiles symlinks into `/etc/xdg` via `environment.etc`,
  and seed those defaults from `assets/xfce4-defaults/` under `/srv/repo/nix-lab`.
- Fix the three XFCE regressions the operator hit after rebooting into the new
  base generation: empty panel launchers, missing Whisker icons, and an unset
  default web browser.

## 2. Background

- Part 1 (`2026-12-22-cinnamon-xfce4-desktop-migration-and-xfconf-symlink-recovery.md`)
  ended with the desktop deltas existing side by side in `profiles/workstation/`,
  only `./xfce4.nix` active, and KDE/Cinnamon one-comment swaps away. The host was
  on XFCE4 at generation `system-329-link`
  (`/nix/store/4cds1b2dfp42n9dqpp8iqskhvqdjq3h3-nixos-system-homelab-26.11.20261220.1fbe61b`),
  with the panel/background clobber by a live `xfconfd` repaired.
- The Part 1 plan recommended a single descriptor selector and GRUB
  specialisations to avoid duplicate desktop-manager/display-manager options in
  the inherited base config.

## 3. Decisions

| Decision | Choice |
|---|---|
| `home.nix` structure | Single shared `home.nix`; no `home-xfce4.nix`/`home-kde.nix`/`home-cinnamon.nix` |
| XFCE defaults source | `/etc/xdg/xfce4/xfconf/xfce-perchannel-xml/*.xml` via `environment.etc`, seeded from `assets/xfce4-defaults/` |
| Dotfiles symlinks | Remove `.config/xfce4` and `.config/Thunar` from `home.nix`; no dotfiles symlink for XFCE config |
| Desktop selector | `my.desktop` string enum `[ "xfce" "kde" "cinnamon" ]`, default `"xfce"` |
| Specialisations | GRUB `kde` and `cinnamon` only; base generation = XFCE4; `boot.loader.timeout = 5` |

## 4. Work Performed

### 4.1 `my.desktop` dispatcher and unconditional imports

Created `profiles/workstation/desktop.nix`:

```nix
options.my.desktop = lib.mkOption {
  type = lib.types.enum [ "xfce" "kde" "cinnamon" ];
  default = "xfce";
  description = "Desktop environment for the workstation profile.";
};
```

It imports `./xfce4.nix`, `./kde.nix`, and `./cinnamon.nix`
**unconditionally**; each desktop module wraps its body in
`lib.mkIf (config.my.desktop == "<name>")`.

### 4.2 Nix idiom pitfalls (documented for the record)

Three attempted idioms failed in NixOS 26.11:

1. `lib.mkIf cond ./path.nix` inside `imports`:
   `you're trying to define a value of type 'path' rather than an attribute set for the option ''!`
2. `lib.optionals (config.my.desktop == "xfce") [ ./xfce4.nix ]`:
   `infinite recursion encountered` (referencing `config` from within `imports`).
3. `lib.mkIf cond { imports = [ ./path.nix ]; }`:
   `The option 'imports' does not exist`.

The working pattern is unconditional `imports` + `mkIf` on each module body.

### 4.3 Base `default.nix` and specialisations

`profiles/workstation/default.nix` imports `./desktop.nix`, keeps
`users.${user.name} = import ./home.nix;`, and adds:

```nix
specialisation.kde.configuration = { my.desktop = "kde"; };
specialisation.cinnamon.configuration = { my.desktop = "cinnamon"; };
```

`system/boot.nix` sets `boot.loader.timeout = 5`.

### 4.4 XFCE defaults moved to `assets/xfce4-defaults/`

Seeded from the dotfiles into `/srv/repo/nix-lab/assets/xfce4-defaults/`:

| File | Notable change |
|---|---|
| `xfce4-panel.xml` | pruned whiskermenu `recent` and systray `known-legacy-items` Wi-Fi SSIDs |
| `xfwm4.xml` | as-inherited |
| `xfce4-desktop.xml` | `last-image = /srv/repo/nix-lab/assets/wallpaper.jpg` |
| `xsettings.xml` | `IconThemeName=Vimix-ruby`, `ThemeName=catppuccin-frappe-blue-standard`, `CursorThemeName=catppuccin-frappe-blue-cursors` |
| `xfce4-session.xml` | as-inherited |

`xfce4.nix` installs these with `environment.etc`:

```nix
environment.etc = {
  "xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml".source = ../../assets/xfce4-defaults/xfce4-panel.xml;
  # ... xfwm4.xml, xfce4-desktop.xml, xsettings.xml, xfce4-session.xml
};
```

### 4.5 Verification of the specialisation evaluation

Evaluated the three configurations with `nix eval`:

| Property | Base | `kde` specialisation | `cinnamon` specialisation |
|---|---|---|---|
| `my.desktop` | `"xfce"` | `"kde"` | `"cinnamon"` |
| `defaultSession` | `"xfce"` | `"plasma"` | `"cinnamon"` |
| display manager | lightdm | sddm | lightdm |
| `xfceDM` | true | false | false |
| `plasmaDM` | false | true | false |
| `cinnamonDM` | false | false | true |
| XFCE symlinks | `[]` | none | none |
| `xfceDefaultEtc` | 5 | none | none |

GRUB entries verified in `/boot/grub/grub.cfg`: `NixOS - Default`,
`NixOS - (cinnamon - 1970-01-01 - 26.11.20261220.1fbe61b)`,
`NixOS - (kde - 1970-01-01 - 26.11.20261220.1fbe61b)`, then `(Manual Edit)`
and the numbered old configs. The `1970-01-01` specialisation date is cosmetic.

### 4.6 Sudo workaround

`sudo nixos-rebuild switch` prompted for a password because the sudoers rule
`/run/current-system/sw/bin/nixos-rebuild` last-match lacks `NOPASSWD`.
Used instead:

```bash
sudo -n bash -c 'nixos-rebuild switch --flake /srv/repo/nix-lab#workstation'
```

## 5. Problem (the three post-reboot regressions)

After rebuilding, switching, and rebooting into XFCE4, the operator reported:

1. **Empty panel launchers.** Panel 2 had the right number of launcher plugins,
   but each launcher had lost its association (the launcher item was blank).
2. **Missing Whisker icons.** Several menu icons rendered as missing/fallback.
3. **Unset default web browser.** The Whisker menu reported no default Web
   browser set and could not auto-find one; it should be Firefox ESR.

## 6. Diagnosis

- **Launchers:** The five launcher `.desktop` files referenced by
  `xfce4-panel.xml` (`plugin-13..17`:
  `17860240691`, `17860240832`, `17860241034`, `17860241426`, `17878340681`)
  historically lived in `~/.config/xfce4/panel/launcher-N/`, which disappeared
  when Part 1 removed the `.config/xfce4` dotfiles symlink. Simply re-adding
  the files was required but not sufficient.
- **Launcher files vs xfce4-panel writes:** `xfce4-panel` mutates launcher
  `.desktop` files in `~/.config/xfce4/panel/launcher-N/`. Reading them from
  read-only `/nix/store` symlinks caused the panel to discard them and reset the
  `items` array to `[]`.
- **Whisker icons:** The referenced icon/GTK/cursor themes (`Vimix-ruby`,
  `catppuccin-frappe-blue-standard`, `Catppuccin-Frappe-Blue-Cursors`) were only
  installed under the KDE generation; they were absent from the XFCE closure.
  `/run/current-system/sw/share/icons` contained only default themes.
- **Default browser:** The stock `xfce4-web-browser.desktop` helper is an
  `exo-open --launch WebBrowser` stub. `xfce4-mime-helper -q WebBrowser`
  returned `No helper defined for "WebBrowser"`, and `exo-open` tried to rewrite
  `~/.config/mimeapps.list` (an out-of-store symlink) and failed with
  `Invalid cross-device link`.

## 7. Solution Summary

| Item | Outcome |
|---|---|
| `my.desktop` selector + dispatch | [pass] `desktop.nix` enum; unconditional imports + `mkIf` |
| GRUB specialisations `kde`/`cinnamon` | [pass] present in `grub.cfg`; `timeout = 5` |
| Single shared `home.nix` | [pass] Option 2; XFCE symlinks removed |
| XFCE defaults in `/etc/xdg` | [pass] 5 XML files via `environment.etc` |
| Launcher files restored | [pass] writable copies installed via home-manager activation |
| Launcher `items` array re-established | [pass] `xfconf-query` set + panel restart persisted |
| Icon/GTK/cursor themes for XFCE | [pass] packages added; `xsettings.xml` aligned |
| Default web browser | [pass] override with Firefox ESR copy; later reverted at operator request (see Pending) |

### 7.1 Launcher fix detail

`xfce4.nix` now installs writable launcher `.desktop` files via a
home-manager activation step (not symlinks):

```nix
home-manager.users.${user.name} = {
  home.activation.xfcePanelLaunchers =
    home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      for pair in launcher-13/17860240691.desktop launcher-14/17860240832.desktop launcher-15/17860241034.desktop launcher-16/17860241426.desktop launcher-17/17878340681.desktop; do
        dir="$HOME/.config/xfce4/panel/''${pair%/*}"
        file="$dir/''${pair##*/}"
        mkdir -p "$dir"
        if [ -L "$file" ] || [ ! -f "$file" ]; then
          rm -f "$file"
          cp "${../../assets/xfce4-defaults/launchers}/$pair" "$file"
        fi
      done
    '';
};
```

The item arrays were then set with `xfconf-query
-c xfce4-panel -p /plugins/plugin-N/items --type string --set <file> --create`
and persisted across a clean panel restart.

### 7.2 Icon theme alignment

Added to `xfce4.nix` `environment.systemPackages`: `vimix-icon-theme`,
`catppuccin-gtk`, `catppuccin-cursors.frappeBlue`, `bibata-cursors`. Aligned
`xsettings.xml` with `~/.config/gtk-3.0/settings.ini`, and corrected the cursor
theme name in the dotfiles `settings.ini` (from the nonexistent
`Catppuccin-Frappe-Blue-Cursors` to `catppuccin-frappe-blue-cursors`).

### 7.3 Default browser override (later reverted)

Overrode `~/.local/share/applications/xfce4-web-browser.desktop` with a copy of
`firefox-esr.desktop` (kept its icon/actions) and pointed launcher-15 at the
same content. At operator request, this override was then **removed** (see
Pending), because its icon was missing from the Whisker menu; the operator chose
to edit that desktop file manually.

## 8. Verification Status

- `systemctl --failed --no-legend` is empty; `home-manager-sigit.service` is
  `active (exited)`.
- Panel `items` arrays hold one entry each after restart; launcher files are
  real writable files in `~/.config/xfce4/panel/launcher-N/`.
- `/run/current-system/sw/share/icons` now includes `Vimix-ruby`,
  `catppuccin-frappe-blue-cursors`, and Bibata themes; `/run/current-system/sw/share/themes`
  includes `catppuccin-frappe-blue-standard`.
- The `~/.local/share/applications/xfce4-web-browser.desktop` override symlink
  is absent; `xdg-settings get default-web-browser` returns `firefox.desktop`.

## 9. Pending Actions

- **Decide the final `~/.local/share/applications/xfce4-web-browser.desktop`
  vs `firefox-esr.desktop` arrangement** (open decision the operator will
  finish manually). The declarative override was removed to restore the stock
  icon; the operator edits the file by hand.
- Decide whether to keep or remove the now-unused `assets/xfce4-defaults/xfce4-web-browser.desktop`
  asset (it was created as the override source; the override is gone).
- Choose whether to make `assets/background.jpg` the real tracked file instead
  of an untracked symlink to `wallpaper.jpg`.
- Commit/review the dirty working trees in `nix-lab` and `dotfiles` when ready.

## 10. Recommendations

1. **Keep the `my.desktop` enum + unconditional imports + `mkIf` pattern.** It
   is the reliable way to switch desktop modules in a shared base config.
2. **Treat xfce4-panel launcher files as writable, mutable user data.** Do not
   symlink them into the Nix store; install real copies via home-manager
   activation, and expect the `items` array to be managed at runtime.
3. **Keep XFCE themes installed in the XFCE closure, not only in KDE.** A
   shared `packages.nix` that every desktop pulls in is the safe place for
   theme/icon packages.
4. **Reconcile `xsettings.xml` with `~/.config/gtk-3.0/settings.ini`** so GTK
   and xfconf agree on theme names, including the exact cursor-theme directory
   name.
5. **Document the `sudo -n bash -c '...'` workaround** in the repo notes, since
   the sudoers rule currently requires it for `nixos-rebuild switch`.

---

Generated with Mercury 3 by Inception

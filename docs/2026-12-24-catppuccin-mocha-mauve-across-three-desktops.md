---
title: "One Mauve, Three Desktops (or: Catppuccin Mocha/Mauve Across XFCE, KDE, and Cinnamon)"
date: 2026-12-24
tags:
  - nixos
  - nix-lab
  - workstation
  - catppuccin
  - xfce4
  - kde-plasma
  - cinnamon
  - theming
  - gtk
  - xfwm4
  - muffin
---

# One Mauve, Three Desktops (or: Catppuccin Mocha/Mauve Across XFCE, KDE, and Cinnamon)

**Date:** 2026-12-24  
**Author:** Codebot  
**Topic:** nixos, nix-lab, workstation, catppuccin, xfce4, kde-plasma, cinnamon, theming, gtk, xfwm4, muffin  

---

## 1. Objective

Unify the `homelab` workstation (`#workstation`, Portege R30-C) on a single dark
Catppuccin Mocha/Mauve look across all three desktop specialisations (XFCE base,
KDE Plasma 6, Cinnamon), then refine the XFCE and Cinnamon window border
behavior to a custom active/inactive split: active `#E0B0FF` (mauve) and inactive
Catppuccin Mocha dark (`#1e1e2e`), matching the KDE active-mauve / inactive-dark
feel the operator preferred.

## 2. Background

The workstation carries three desktop environments behind `my.desktop`
(`"xfce"` base, `"kde"` and `"cinnamon"` GRUB specialisations; see the
`Workstation desktop specialisations` series). After the DE trim and idle
footprint work, the desktops were functional but visually inconsistent: stock
Mint-Y themes remained in places, KDE/GTK pointers diverged per user profile,
and Cinnamon still carried GTK2-era theming baggage from earlier experiments.

The operator chose a single flavor/accent for the whole machine: Catppuccin
`mocha` (darkest flavor) with `mauve` accent. The constraint was practical, not
cosmetic: the same look had to survive a per-DE reboot, not just a live
`xfconf-query`/`gsettings` poke in a running session.

## 3. Problem

"Install the Catppuccin packages" was the easy part. Making the theme actually
apply, per DE, at boot, without breaking `home-manager-sigit.service`, exposed
four separate problems:

| Problem | Symptom | Root cause |
|---|---|---|
| Duplicate cursor package | `pkgs.buildEnv` conflict on `share/icons/catppuccin-mocha-mauve-cursors/hyprcursors/not-allowed.hlc` | `catppuccin/nix` cursors module and `theming.nix`/GTK cursor package both installed the same cursor output |
| HM activation clobber | `nixos-rebuild`/activation failed (`status=4/NOPERMISSION`) | HM refused to overwrite unmanaged `~/.config/mozilla/firefox/profiles.ini` and GTK `settings.ini` / `.gtkrc-2.0` |
| Session-dbus activation races | `home-manager-sigit.service` failed on boot; theme pointers never applied | XFCE used `xfconf-query` over a session bus that was not ready (and also ran on KDE); Cinnamon used a bare `gsettings` hook that could not commit to dconf without a graphical session D-Bus |
| DE-specific decoration gaps | XFCE borders missing/muted; Cinnamon terminal colors absent | `catppuccin-gtk` ships only `xfwm4/themerc` (no PNG border assets), and `catppuccin.xfce4-terminal.enable` injected a fatal `xfconfSettings` activation hook on Cinnamon/KDE |

The later border-refinement pass added a fifth problem: Muffin (Cinnamon 6.6)
does not read the CSS file we first patched, and GTK3 silently rejects
`!important`.

## 4. Work Performed

All configuration changes landed in `/srv/repo/nix-lab` on `main` (plus one
dotfiles GTK pointer commit). The nixpkgs pin stayed at
`github:NixOS/nixpkgs/1fbe61b5b2777efca71359c92e61e1a638760997`
(`nixos-unstable`, 2026-12-20). No rebuild/switch was performed by the agent
during the final border-fix verification beyond Nix builds and `nix flake check`;
the operator rebuilt/switched and rebooted per DE to confirm.

### 4.1 Commits (theming arc)

| Commit | Subject | Key files |
|---|---|---|
| `b34dbebee84ae179bd8b21a3e51caa7f5dbc2907` | `workstation: add catppuccin/nix unified Mocha/Mauve theming across DEs` | `flake.nix`, `flake.lock`, `theming.nix`, `home.nix`, `xfce4.nix`, `cinnamon.nix`, `kde.nix`, `packages.nix` |
| `f889c367c9ce3ce760c56015f6845d3a67bc1413` | `workstation: fix catppuccin theming to actually apply per-DE` | `home.nix`, `xfce4.nix`, `kde.nix` |
| `905890db8d08bb30988e1eeebe539795fbbac0cc` | `fix: avoid duplicate catppuccin cursor package in home env` | `home.nix`, `theming.nix` |
| `0e2e8a0a0fc7b2b87090e9edd0a6677725bfdb51` | `fix: resolve home-manager activation clobber conflicts (Firefox + GTK)` | `home.nix` |
| `1877eec878d933bfe89da748a3edbbe07e88202c` | `workstation: make DE theme activation robust (no session-dbus races)` | `xfce4.nix`, `cinnamon.nix`, `home.nix` |
| `1dcdfc2ad73f512834d84422a90c7dbc6316ace9` | `workstation: declarative terminal colors, Cinnamon dconf, Mint-Y-Dark-Purple borders` | `home.nix`, `cinnamon.nix`, `xfce4.nix` |
| `6b5c28e551fe1ca8faf98af04c76012793b851a9` | `workstation: generate mauve (#E0B0FF) xfwm4 theme for XFCE borders` | `xfce4.nix`, `xfwm4-theme.nix`, `assets/recolor-xfwm4.py` |
| `3f9b50bc2d927882101ade0b5061c0181cc82e33` | `workstation: mauve (#E0B0FF) active Cinnamon window borders` | `cinnamon.nix`, `cinnamon-theme.nix` |
| `5be62368399c30069d3580802e19b9e8e70839d4` | `workstation: fix Cinnamon mauve borders by patching gtk-dark.css` | `cinnamon-theme.nix` |

Dotfiles (separate repo, `/srv/repo/dotfiles`):

| Commit | Subject |
|---|---|
| `505af946d2b0a678e8bd903c12ff313427ea5da2` | `gtk: point GTK config at catppuccin Mocha/Mauve theme/icons/cursor` |

Range: `3b45bbf..5be6236` in `nix-lab` = 13 files changed, 705 insertions, 30
deletions (`git diff --stat 3b45bbf..5be6236`).

### 4.2 Catppuccin/nix wiring (b34dbeb)

`flake.nix` gained the `catppuccin` input
(`github:catppuccin/nix`, locked rev `f487f55be3ef07adbd74b6bb26522a9c16b64b46`)
and passed `catppuccin.nixosModules.catppuccin` into the workstation module
(imported at top level, since the module uses `catppuccin.*` option paths, not
`programs.catppuccin.*`).

`profiles/workstation/theming.nix` set the global knobs:

```nix
catppuccin = {
  enable = true;
  inherit flavor accent;  # "mocha" / "mauve"
  autoEnable = false;
  grub.enable = true;
  sddm.enable = true;
};
```

It also installed the exact rendered packages the DE pointers reference:
`catppuccin-gtk` (`variant=mocha`, `accents=[mauve]`), `catppuccin-kde`
(`flavour=[mocha]`, `accents=[mauve]`), `catppuccin-papirus-folders`, and
KVantum (`libsForQt5.qtstyleplugin-kvantum` + `kdePackages.qtstyleplugin-kvantum`).
`home.nix` enabled the HM-side modules (`catppuccin.cursors.enable = true`,
`catppuccin.kvantum.enable = true`) and declared the shared pointer names:

| Surface | Value |
|---|---|
| GTK theme | `catppuccin-mocha-mauve-standard` |
| Icon theme | `Papirus-Dark` |
| Cursor theme | `catppuccin-mocha-mauve-cursors` (size 24) |
| KDE color scheme | `CatppuccinMochaMauve` (`Catppuccin Mocha Mauve`) |
| Firefox/cursors/KVantum | managed by catppuccin/nix HM modules (`enable = true`) |

### 4.3 Activation fixes (f889c36 -> 1dcdfc2)

The package-only wiring was not enough; per-user files and activation hooks won
over it. The fixes, in order:

1. **Per-DE pointers moved to declarative user files** (f889c36). GTK moved from
   a mutable dotfiles `settings.ini` to the HM `gtk` module; XFCE got per-user
   `xfconf` channel values; KDE got `~/.config/kdeglobals` with the correct
   scheme name `CatppuccinMochaMauve`.
2. **Cursor conflict removed** (905890d). The HM cursor module owns the cursor
   package; the duplicate `catppuccin-cursors.mochaMauve` entry was removed from
   the GTK cursor package slot and from `theming.nix`.
3. **Clobber conflicts removed** (0e2e8a0). The real Firefox profile
   (`~/.config/mozilla/firefox/fd6ODl6f.Profile 1`, `profiles.ini`) was left
   unmanaged; `catppuccin.firefox` HM wiring was disabled. GTK was switched from
   the HM `gtk` module to explicit `home.file` entries with `force = true` for
   `.gtkrc-2.0` and `gtk-3.0/gtk-4.0/settings.ini`.
4. **Session-dbus races removed** (1877eec). XFCE xfconf moved to declarative
   `xdg.configFile` XML channels (no `xfconf-query` at activation). Cinnamon's
   bare `gsettings` hook was replaced (and later superseded) so activation no
   longer fatally depended on a graphical-session bus. Cinnamon shell fell back
   to `Mint-Y-Dark-Purple` (closest dark-purple tint present; `Mint-Y-yaru` was
   requested but not installed).
5. **xfconf/dconf activation eliminated** (1dcdfc2). `catppuccin.xfce4-terminal.enable`
   was turned off because its generated `load-xfconf` activation injected 10
   `xfconf-query` calls that failed on Cinnamon/KDE boot (`Failed to set property`
   / session bus mismatch) and took `home-manager-sigit.service` down. The Mocha
   palette was written declaratively to
   `~/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-terminal.xml` (keeping the
   user's `Monospace 11` / misc settings). Cinnamon moved to declarative
   `dconf.settings` (HM's `dconf load` under `dbus-run-session`). XFCE window
   borders moved to `Mint-Y-Dark-Purple` because Catppuccin's xfwm4 theme has no
   PNG assets.

Verified after 1dcdfc2 (Nix builds, not a live switch by the agent): base toplevel
`/nix/store/fy3i4fc0pyabp7h1z658six498hfm156-nixos-system-homelab-26.11.20261220.1fbe61b`,
KDE specialisation `/nix/store/0nykibxzlwhfbnpzrfsj179b46l06dgp-...`,
Cinnamon specialisation `/nix/store/02hqp1xbibkyrhcsbm2blanp7ap54nc7-...`;
HM activation hook scan reported `xfconf=0 dconf=0` for base/KDE and
`xfconf=0 dconf=1` for Cinnamon (`dconf load` path); Cinnamon generated
`hm-dconf.ini` contained the expected Catppuccin keys and
`Mint-Y-Dark-Purple` shell name; `nix flake check` passed.

### 4.4 XFCE mauve border theme (6b5c28e)

`Mint-Y-Dark-Purple` solved "borders exist", not "borders are mauve": its
`title-1-active.png` / `title-1-inactive.png` palettes were dark grey
(`[(34,34,38),(46,46,46)]`), and the active/inactive files were identical.
`catppuccin-mocha-mauve-standard/xfwm4/` contained only `themerc` (no PNG
assets), so xfwm4 could not render Catppuccin borders from it.

The operator supplied the target active color `#E0B0FF` and asked for the KDE-like
split (active mauve, inactive dark). XFCE 4.20 exposes no border-color GUI
(Window Manager -> Style picks theme; Window Manager Tweaks -> Compositor only
adjusts opacity such as `/general/inactive_opacity`), so the color had to live in
theme assets.

`profiles/workstation/xfwm4-theme.nix` builds `catppuccin-mocha-mauve-xfwm4` by
copying `pkgs.mint-themes` (`/nix/store/...-mint-themes-2.4.5/share/themes/Mint-Y-Dark-Purple/xfwm4`,
60 PNG assets) and recoloring it with
`profiles/workstation/assets/recolor-xfwm4.py` (stdlib Python, deterministic):

| Role | Color |
|---|---|
| active frame base | `#E0B0FF` |
| active frame shade | `#C79AE8` |
| inactive frame base | `#1E1E2E` (Catppuccin Mocha base) |
| inactive frame shade | `#2A2A3E` |
| active glyph/title text | `#11111B` (dark on mauve) |
| inactive glyph/title text | `#A6ADC8` (light on dark) |

The script rewrites paletted PNG `PLTE` entries and recolors opaque RGBA pixels
by luminance classification (background vs glyph), preserving source alpha and
PNG structure. `xfce4.nix` installs the theme and sets
`/general/theme = "catppuccin-mocha-mauve-xfwm4"` (with `frame_opacity=100`,
`inactive_opacity=100`).

Verified: 60 PNGs valid; base toplevel
`/nix/store/xhk31f06iza2gi3scnjcr0wn5qcfvcdm-nixos-system-homelab-26.11.20261220.1fbe61b`
built; theme `/nix/store/q4clpghhpg2ajyfsah77lb29pmrxs1jw-catppuccin-mocha-mauve-xfwm4`
present in closure; KDE/Cinnamon specialisations unchanged; `nix flake check`
passed.

### 4.5 Cinnamon mauve border theme (3f9b50b, 5be6236, working-tree fix)

Cinnamon/Muffin does not use xfwm4 PNGs. Muffin 6.6.3 (`/nix/store/63kcdw6danz17ijr0k590cwlpmxs602z-muffin-6.6.3`)
renders server-side decorations through GTK3 style contexts. Inspection of
`libmuffin.so.0.0.0` (`strings`/`objdump`) confirmed the frame-render path:

- `meta_theme_create_style_info` reads `gtk-theme-name` and calls
  `gtk_css_provider_get_named(theme_name, "dark")` (variant `"dark"`),
  which selects `gtk-3.0/gtk-dark.css` (not `gtk.css`).
- `create_style_context` builds a widget path equivalent to
  `window.ssd > headerbar.titlebar.horizontal.default-decoration`
  (object names/classes: `window`/`ssd`/`background`, then
  `headerbar`/`titlebar`/`horizontal`/`default-decoration`).

`cinnamon-theme.nix` derives `catppuccin-mocha-mauve-borders` from
`catppuccin-mocha-mauve-standard` (same Mocha/Mauve base) and overrides the
window-decoration colors in all four GTK CSS files
(`gtk-3.0/gtk.css`, `gtk-3.0/gtk-dark.css`, `gtk-4.0/gtk.css`,
`gtk-4.0/gtk-dark.css`): `@define-color wm_*` values replaced in place, plus
titlebar/headerbar rules appended last. `cinnamon.nix` installs the theme and
points both `org/cinnamon/desktop/interface gtk-theme` and
`org/cinnamon/desktop/wm/preferences theme` at
`catppuccin-mocha-mauve-borders` (shell theme left as `Mint-Y-Dark-Purple`).

The first two Cinnamon attempts exposed two real bugs:

| Attempt | Change | Result |
|---|---|---|
| `3f9b50b` | appended `wm_*` and `.titlebar` overrides to `gtk.css` / `gtk-4.0/gtk.css` | no effect; Muffin loaded `gtk-dark.css` and `.titlebar` lost specificity to `.titlebar.default-decoration` |
| `5be6236` | patched all 4 files incl. `gtk-dark.css`; added `!important` | no effect; GTK3 CSS parser rejects `!important` (`Junk at end of value for background-color`) so the declarations were dropped |

The working fix (applied in the working tree, built, switched by the operator,
not yet committed at report time) removed `!important` and used
higher-specificity selectors that match Muffin's frame path:

```css
window.ssd > headerbar.titlebar.horizontal.default-decoration,
headerbar.titlebar.default-decoration,
.titlebar.default-decoration,
headerbar.default-decoration,
.titlebar,
headerbar { background-color: #e0b0ff; color: #11111b; border-color: #c79ae8; }
```

(and the `:backdrop` equivalents for `#1e1e2e` / `#a6adc8`).

## 5. Diagnosis

The session had one theme goal but three different rendering stacks:

- **KDE Plasma** reads `kdeglobals`/color-scheme names and already honored the
  Catppuccin Mauve scheme once the scheme name/file was correct.
- **XFCE/xfwm4** draws window borders from theme PNG assets, not from GTK CSS
  colors and not from a GUI color picker. Catppuccin-gtk's xfwm4 directory has no
  PNGs, and Mint-Y "Purple" titlebars are visually dark grey.
- **Cinnamon/Muffin 6.6** draws SSD borders through GTK3 CSS, but only the CSS
  file selected by `gtk_css_provider_get_named(name, "dark")` matters, and GTK3
  silently drops declarations it cannot parse.

The HM activation failures were orthogonal but blocking: the theme files were
correct on disk in the Nix store, but `home-manager-sigit.service` died before
placing them. The decisive fix was to stop asking activation hooks to talk to a
session bus at boot (`xfconf-query`, bare `gsettings`) and instead write
declarative files (`xdg.configFile`, `dconf.settings`/`dconf load` in a private
dbus-run-session).

## 6. Preliminary Assessment

The end state is operator-confirmed as good on all three DEs: KDE, XFCE, and
Cinnamon all show mauve accent/icons and the active-mauve / inactive-dark window
border split (`"everything is perfect now..."`, operator message, 2026-12-24).

The assessment is grounded by:

- clean `nix flake check` after each change set;
- base/KDE/Cinnamon NixOS toplevel builds for the declarative-activation commit;
- Cinnamon `hm-dconf.ini` showing `gtk-theme='catppuccin-mocha-mauve-borders'`
  and `theme='catppuccin-mocha-mauve-borders'`;
- XFCE xfwm4 theme derivation present in the built closure (60 PNGs);
- a GTK3 CSS probe compiled against `gtk+3-3.24.52-dev` that loaded the fixed
  `gtk-dark.css` and resolved Muffin's
  `window.ssd > headerbar.titlebar.horizontal.default-decoration` to
  `active bg=#e0b0ff fg=#11111b`, `backdrop bg=#1e1e2e fg=#a6adc8` (while the
  same probe resolved `catppuccin-mocha-mauve-standard` to
  `active bg=#181825`, `backdrop bg=#1e1e2e`);
- live `gsettings` on Cinnamon reporting `catppuccin-mocha-mauve-borders` for
  both `gtk-theme` and `org.cinnamon.desktop.wm.preferences theme`, and
  `/run/current-system/sw/share/themes/catppuccin-mocha-mauve-borders` resolving
  to `/nix/store/v46csfnnxrx6rwm94hycf22y61pb1y1z-catppuccin-mocha-mauve-borders/...`.

The only unresolved repo fact is the uncommitted working-tree fix described in
section 4.5 / Pending Actions.

## 7. Solution Summary

| Layer | Final mechanism |
|---|---|
| Nix wiring | `catppuccin/nix` flake input; `catppuccin.flavor=mocha`, `catppuccin.accent=mauve`, `autoEnable=false` |
| Boot/login | `catppuccin.grub.enable=true`, `catppuccin.sddm.enable=true` |
| GTK apps (all DEs) | forced `home.file` `gtk-3.0/4.0/settings.ini` + `.gtkrc-2.0` -> `catppuccin-mocha-mauve-standard` / `Papirus-Dark` / `catppuccin-mocha-mauve-cursors` |
| Qt/Kvantum | `catppuccin.kvantum.enable=true` + `qt5ct`/`qt6ct` `style=kvantum` |
| KDE | declarative `~/.config/kdeglobals` (`ColorScheme=CatppuccinMochaMauve`, `Icons/Theme=Papirus-Dark`) |
| XFCE terminal | declarative `xfce4-terminal.xml` with Catppuccin Mocha palette (no xfconf hook) |
| XFCE borders | generated `catppuccin-mocha-mauve-xfwm4` (Mint-Y-Dark-Purple PNG geometry recolored to `#E0B0FF` active / `#1E1E2E` inactive) |
| Cinnamon colors | declarative `dconf.settings` (`dconf load` in private dbus-run-session) |
| Cinnamon borders | derived `catppuccin-mocha-mauve-borders` GTK theme; `wm_*` + titlebar/default-decoration overrides in all gtk3/gtk4 `gtk.css` + `gtk-dark.css` files; no `!important` |
| Firefox | intentionally unmanaged (`profiles.ini` left alone) |

## 8. Verification Plan

For future changes to this theme stack:

```bash
cd /srv/repo/nix-lab
git status --short
nix flake check

# Build all three targets
nix build --no-link --print-out-paths '.#nixosConfigurations.workstation.config.system.build.toplevel'
nix build --no-link --print-out-paths '.#nixosConfigurations.workstation.config.specialisation.kde.configuration.system.build.toplevel'
nix build --no-link --print-out-paths '.#nixosConfigurations.workstation.config.specialisation.cinnamon.configuration.system.build.toplevel'

# Confirm HM activation has no xfconf hook
nix eval --json '.#nixosConfigurations.workstation.config.home-manager.users.sigit.home.activation' \
  | python3 -c "import json,sys; [print(k, 'xfconf-query='+str(str(v).count('xfconf-query'))) for k,v in json.load(sys.stdin).items()]"

# Confirm Cinnamon dconf payload
nix eval --raw '.#nixosConfigurations.workstation.config.specialisation.cinnamon.configuration.home-manager.users.sigit.home.activation.dconfSettings.data'
```

After a rebuild/switch, verify live per DE:

```bash
# XFCE
xfconf-query -c xfwm4 -p /general/theme
xfconf-query -c xsettings -p /Net/ThemeName

# Cinnamon
gsettings get org.cinnamon.desktop.interface gtk-theme
gsettings get org.cinnamon.desktop.wm.preferences theme
readlink -f /run/current-system/sw/share/themes/catppuccin-mocha-mauve-borders

# KDE
readlink -f ~/.config/kdeglobals
grep -E 'ColorScheme|Name=|Theme=' ~/.config/kdeglobals | head
```

## 9. Pending Actions

- Commit the final Cinnamon CSS-specificity fix in
  `/srv/repo/nix-lab/profiles/workstation/cinnamon-theme.nix` (working tree
  currently modifies that file: removes `!important`, adds
  `window.ssd > headerbar.titlebar.horizontal.default-decoration` selectors,
  updates comments). The running system was switched from this dirty tree, so
  git and the deployed system disagree until this is committed.
- Consider whether the Cinnamon *shell* theme (`Mint-Y-Dark-Purple`) should also
  be recolored toward `#E0B0FF`; it was left unchanged and still carries Mint
  purple accents.
- If a nixpkgs bump changes `mint-themes` xfwm4 asset names or Catppuccin GTK
  structure, re-run the XFCE recolor build and the Cinnamon GTK3 probe.

## 10. Recommendations

1. Keep DE theme state declarative (`xdg.configFile` / `dconf.settings` /
   generated theme derivations). Do not reintroduce runtime `xfconf-query` or
   bare `gsettings` HM activation hooks; they fail under session-bus timing and
   cross-DE activation.
2. Treat XFCE and Cinnamon window borders as separate rendering systems: xfwm4
   needs PNG assets, Muffin needs GTK3 CSS (`gtk-dark.css` for the dark variant).
   A fix in one does not imply a fix in the other.
3. When debugging GTK3 CSS, probe with `gtk_css_provider_load_from_path` and a
   style context matching the real widget path; GTK3's silent parse failures
   (including unsupported `!important`) are easy to miss in a live session.
4. Keep Firefox profile management out of HM unless the profile layout is also
   declarative; `profiles.ini` clobber is a hard activation failure.
5. Commit the dirty `cinnamon-theme.nix` fix before the next rebuild so the git
   history matches the running system.

---

Generated with iceman-free by OpenCode

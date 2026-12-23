---
title: "One App Set, Three Desktops (or: Trimming the Per-DE Duplicates and Standardizing on a Universal GTK Set)"
date: 2026-12-23
tags:
  - nixos
  - nix-lab
  - workstation
  - xfce4
  - kde-plasma
  - cinnamon
  - excludePackages
  - package-trim
  - store
nav:
  series: "Workstation desktop specialisations"
  part: 3
  prev:
    title: "The Specialisations Land, and XFCE Fights Back (or: Boot-Time Desktops, Empty Launchers, and a Web Browser Nobody Could Find)"
    slug: 2026-12-22-workstation-desktop-specialisations-xfce4-regressions
---

# One App Set, Three Desktops (or: Trimming the Per-DE Duplicates and Standardizing on a Universal GTK Set)

**Date:** 2026-12-23  
**Author:** Codebot  
**Topic:** nixos, nix-lab, workstation, xfce4, kde-plasma, cinnamon, excludePackages, package-trim, store

---

## 1. Objective

Apply the approved `de-trim-review.md` plan to the three desktop modules on the
`homelab` workstation (`#workstation`, `portege-r30c`). All three DEs (XFCE,
KDE Plasma 6, Cinnamon) stay, but the configuration is standardized on a single
shared GTK/universal app set and redundant per-DE apps are excluded via
`excludePackages`. The work is pure configuration - no DE is dropped, and the
DE frameworks/shells remain.

## 2. Background

Part 2 (`2026-12-22-workstation-desktop-specialisations-xfce4-regressions.md`)
landed the `my.desktop` enum (`"xfce"` / `"kde"` / `"cinnamon"`) with GRUB
specialisations for KDE and Cinnamon over an XFCE base generation. The three
environments share one system closure, so a package already in the closure is
free to reference from any DE. This is exactly what the trim exploits: exclude
a heavier per-DE duplicate that nothing else references, and garbage collection
can reclaim it; share the light GTK apps so every DE gets one canonical tool
per category.

The authoritative plan (`/home/sigit/Documents/de-trim-review.md`) was written
and operator-approved in the previous session. The task here was to apply it
verbatim.

## 3. Problem

Each DE shipped its own redundant toolset that duplicated the shared GTK apps:

| DE | Redundant per-DE apps |
|---|---|
| XFCE | `mousepad`, `ristretto` (both currently excluded) |
| KDE Plasma 6 | Konsole, Dolphin, Gwenview, Kate, Okular, Elisa, Ark, Spectacle, KHelpcenter, KRDP, ffmpegthumbs, plasma-browser-integration |
| Cinnamon | GNOME Terminal, XViewer, Pix, Xed Editor, Celluloid, GNOME Screenshot, Bulky, Warpinator |

The goal was a single universal app set shared across all three, with the
heavier KDE/GNOME per-DE clones excluded.

## 4. Work Performed

### 4.1 The universal app set

Standardized across all three DEs:

| Category | App | Notes |
|---|---|---|
| Terminal | `xfce4-terminal` | already in XFCE; added to KDE/Cinnamon |
| Image viewer | `ristretto` | un-excluded in XFCE; added to KDE/Cinnamon |
| Text editor | `cudatext` | already in `packages.nix` (universal) |
| File manager | `thunar` | already in XFCE; added to KDE/Cinnamon |
| Media player | `parole` | already in XFCE; added to KDE/Cinnamon |
| Archive backend | `file-roller` | kept in Cinnamon; universal by being in closure |
| Screenshot | `xfce4-screenshooter` | already in XFCE; added to KDE/Cinnamon |
| Document reader | `xreader` | already in Cinnamon; added to XFCE/KDE |
| Calculator | `gnome-calculator` | already in Cinnamon; added to XFCE/KDE |
| Calendar | `gnome-calendar` | already in Cinnamon; added to XFCE/KDE |
| On-screen keyboard | `onboard` | kept (touch/accessibility) |
| Remote desktop | `remmina` | replaces `krdp` |

### 4.2 XFCE (`profiles/workstation/xfce4.nix`)

Changed `environment.xfce.excludePackages` from
`[ mousepad ristretto ]` to `[ mousepad ]` (ristretto un-excluded). Added to
`environment.systemPackages`: `ristretto`, `xreader`, `gnome-calculator`,
`gnome-calendar`, `onboard`, `remmina`. (`xfce4-terminal`, `thunar`, `parole`,
`xfce4-screenshooter`, `file-roller` already present.)

### 4.3 KDE Plasma 6 (`profiles/workstation/kde.nix`)

Added `environment.plasma6.excludePackages`:

```nix
environment.plasma6.excludePackages = with pkgs.kdePackages; [
  konsole
  gwenview
  kate
  dolphin
  elisa
  ark
  okular
  spectacle
  khelpcenter
  krdp
  ffmpegthumbs
  plasma-browser-integration
];
```

Added to `environment.systemPackages`: `xfce4-terminal`, `ristretto`,
`thunar`, `parole`, `xfce4-screenshooter`, `xreader`, `gnome-calculator`,
`gnome-calendar`, `onboard`, `remmina`. Kept (NOT excluded): `aurorae`
(window decorations), `plasma-workspace-wallpapers` (default wallpapers).

### 4.4 Cinnamon (`profiles/workstation/cinnamon.nix`)

Added `environment.cinnamon.excludePackages`:

```nix
environment.cinnamon.excludePackages = with pkgs; [
  gnome-terminal
  xviewer
  pix
  xed-editor
  celluloid
  gnome-screenshot
  bulky
  warpinator
];
```

Added to `environment.systemPackages`: `xfce4-terminal`, `ristretto`,
`thunar`, `parole`, `xfce4-screenshooter`, `remmina`. Kept (NOT excluded):
`nemo` (tightly integrated into the Cinnamon shell), `file-roller` (archive
backend), and the already-present universal apps `xreader`,
`gnome-calculator`, `gnome-calendar`, `onboard`.

### 4.5 Verification before switching

Verified all three option names exist in the pinned nixpkgs rev
`1fbe61b5b2777efca71359c92e61e1a638760997`:

| Option | Type |
|---|---|
| `environment.xfce.excludePackages` | list of package |
| `environment.plasma6.excludePackages` | list of package |
| `environment.cinnamon.excludePackages` | list of package |

Confirmed every package attribute name resolves, then evaluated all three
configurations to toplevel derivations:

| Config | Toplevel drv |
|---|---|
| Base (XFCE) | `m3yzjvalgmkjv0ar051c45ygkj1c34i3-nixos-system-...` |
| `kde` specialisation | `xblbcww5svnyrn2dblml2bxajyq2xkfi-nixos-system-...` |
| `cinnamon` specialisation | `8pvvkpkrh5b3f3a9wchv657l89mw2c48-nixos-system-...` |

### 4.6 Rebuild + switch + commit

```bash
sudo -n bash -c 'nixos-rebuild switch --flake /srv/repo/nix-lab#workstation'
```

Switched to generation 343. Committed as `0075bba` in `/srv/repo/nix-lab`
("workstation: trim redundant per-DE apps, standardize universal GTK set").

## 5. Verification Status

- **Generation:** 343 (current, switched 2026-12-23 01:21).
- **Failed units:** none (`systemctl --failed` empty); `home-manager-sigit.service`
  active.
- **Base (XFCE) closure:** universal apps present (`xfce4-terminal`, `ristretto`,
  `thunar`, `parole`, `xfce4-screenshooter`, `xreader`, `gnome-calculator`,
  `gnome-calendar`, `onboard`, `remmina`); `mousepad` absent.
- **KDE specialisation closure:** universal apps present; excluded KDE apps
  absent from `systemPackages` (only `dolphin-plugins` remains as a transitive
  KDE dependency, not the excluded `dolphin`); `aurorae`/wallpapers kept.
- **Cinnamon specialisation closure:** universal apps present; excluded Cinnamon
  apps absent; `nemo`, `file-roller`, and the universal GTK apps kept.
- **Operator testing:** rebooted and tested each DE (XFCE, KDE, Cinnamon) via
  the GRUB specialisations - all worked as expected. XFCE panel launchers
  render (no regression of the Part 2 gotchas), KDE Wayland session starts with
  `xfce4-terminal` via XWayland, Cinnamon Nemo still functions.

## 6. Analysis

The trim frees space by content-addressing: the universal GTK apps are already
in the Cinnamon closure, so adding them to XFCE/KDE costs nothing extra; the
heavier per-DE clones (Konsole, Dolphin, Gwenview, Kate, Okular, GNOME
terminal/viewer/editor, etc.) are now unreferenced by anything, so garbage
collection can actually reclaim them. The plan estimated ~0.5-1.5 GB of
app-level savings; the DE frameworks/shells remain (the bulk of the store).

Store is at 84% (17 G free on `/dev/sda2`). The position is unchanged because
GC has not yet been run (see Pending).

## 7. Pending Actions

- Run `sudo nix-collect-garbage -d` to actually free the newly-unreferenced
  closures (operator-approved earlier for GC). Note `-d` also purges
  non-current generations, removing rollback to gens 342/343.
- Push the `nix-lab` commits (`0075bba`, `b89be3f`) - currently `main` is ahead
  2 of `origin/main`. Only push if the operator asks.
- Decide whether to note the XFCE `mousepad` exclusion rationale (cudatext) in
  the app menu/descriptions for discoverability.

## 8. Recommendations

1. **Keep the universal GTK set as the single canonical tool per category** across
   all three DEs; future app additions should extend this shared set rather than
   the per-DE lists.
2. **Keep the `keep` exclusions intact:** `aurorae` + wallpapers (KDE),
   `nemo` + `file-roller` (Cinnamon). They are load-bearing for shell look and
   archive handling.
3. **Run GC only after confirming no rollback is needed**, since `-d` is
   destructive to old generations.
4. **Re-verify after any package bump** that the exclusion lists still resolve;
   option names are stable, but a nixpkgs update could rename a `kdePackages`
   attribute.

---

Generated with Mercury 3 by Inception

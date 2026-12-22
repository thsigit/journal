---
title: "Cinnamon, XFCE4, and the Symlink That Ate Its Own Panels (or: One Workstation, Three Desktops, and a Live xfconfd)"
date: 2026-12-22
tags:
  - nixos
  - nix-lab
  - workstation
  - cinnamon
  - xfce4
  - kde-plasma
  - home-manager
  - xfconf
  - dotfiles
  - idle-benchmark
nav:
  series: "Workstation desktop specialisations"
  part: 1
  next:
    title: "The Specialisations Land, and XFCE Fights Back (or: Boot-Time Desktops, Empty Launchers, and a Web Browser Nobody Could Find)"
    slug: 2026-12-22-workstation-desktop-specialisations-xfce4-regressions
---

# Cinnamon, XFCE4, and the Symlink That Ate Its Own Panels (or: One Workstation, Three Desktops, and a Live xfconfd)

**Date:** 2026-12-22  
**Author:** Codebot  
**Topic:** nixos, nix-lab, workstation, cinnamon, xfce4, kde-plasma, home-manager, xfconf, dotfiles, idle-benchmark

---

## 1. Objective

Give the `homelab` workstation (`#workstation`, machine `portege-r30c`) two alternative
desktop deltas next to the existing KDE Plasma 6 one - Cinnamon and XFCE4 - without
deleting `profiles/workstation/kde.nix`, so each desktop can be built, booted, and
measured under the same idle conditions. Secondary goals during the same session:
remove the Android Studio option and mentions (this machine does not have it),
capture comparable idle CPU/RAM snapshots for KDE, Cinnamon, and XFCE4, wire
`home.nix` to the XFCE4 dotfiles, and hand off a design plan for boot-time
specialisations to the next session.

## 2. Background

The host was running NixOS `26.11.20261220.1fbe61b` (Zokor) on the `nix-lab` flake
(`/srv/repo/nix-lab`), with `profiles/workstation/default.nix` importing
`./kde.nix` (Plasma 6, SDDM, Wayland default) plus `./packages.nix`, and
`home-manager.nixosModules.home-manager` with `users.sigit = import ./home.nix`.
`home.nix` is shared user config that symlinks out-of-store files from
`/srv/repo/dotfiles`; the KDE migration on 2026-12-14 (commit `86f65e4`) had
removed the `.config/xfce4` and `.config/Thunar` symlinks while leaving the
data on disk in `/srv/repo/dotfiles`. Historical XFCE config was recoverable
from `86f65e4^:profiles/workstation/xfce4.nix` and the dotfiles git history.
GRUB is the bootloader (`system/boot.nix`, enabled 2026-12-22), and
`system/grub-failsafe.nix` adds a manual-edit entry.

## 3. Problem

Three distinct problems surfaced in sequence:

1. **Flake visibility of new files.** A new `.nix` file created inside the git
   flake is invisible to Nix until git knows about it; the first build failed
   with `Path 'profiles/workstation/cinnamon.nix' in the repository
   "/srv/repo/nix-lab" is not tracked by Git`.
2. **Comparable measurements.** The first Cinnamon snapshot was taken ~3 minutes
   after boot, with services warming up, no Firefox process, and two interactive
   `opencode --continue` clients running; it was not comparable to the KDE
   baseline (3h11m uptime, konsole + Firefox open, one opencode client).
3. **XFCE panel/wallpaper restore clobbered by live `xfconfd`.** After wiring
   `home.nix` to symlink `~/.config/xfce4` into `/srv/repo/dotfiles`, XFCE
   panels were not restored (no panel 3, panel 1 misplaced, panel 2 launchers
   empty) and the desktop background was not applied. Root cause was an
   activation-order bug: a running `xfconfd` holding boot-default settings
   wrote those defaults *through the symlink* into the dotfiles repo.

## 4. Work Performed

### 4.1 Cinnamon delta and Android Studio removal

Created `profiles/workstation/cinnamon.nix` (LightDM, Cinnamon X11 session,
`defaultSession = "cinnamon"`, auto-login `sigit`, PipeWire/ALSA/pulse,
`programs.dconf.enable`, `wl-clipboard`/`xclip`). Left `kde.nix` untouched.
Switched `profiles/workstation/default.nix` to import `./cinnamon.nix` with
`./kde.nix` kept commented for rollback.

Removed Android Studio from the toolchain bundle on the operator's statement
that this machine does not have it:

- Deleted `android.withStudio` from `common/rea-tools/default.nix` and removed
  `++ lib.optionals cfg.android.withStudio [ pkgs.android-studio ]` from
  `common/rea-tools/android.nix`.
- Removed `withStudio = false` and Android Studio comments from
  `profiles/workstation/default.nix` and `profiles/server/default.nix`.
- Updated `common/rea-tools/README.md` to describe `server`/`workstation` as the
  headless toolchain set.

### 4.2 Flake visibility fix

Ran `git -C /srv/repo/nix-lab add -N profiles/workstation/cinnamon.nix` (intent
to add, no commit). Same command was applied later for `xfce4.nix`.

### 4.3 Idle snapshots and the two-opencode discovery

Captured three snapshots under `/home/sigit/desktop-idle-snapshots/` with a
consistent script: timestamp, host, `nixos-version`, kernel, uptime, loadavg,
`loginctl` session + `XDG_*`, `lscpu`, `free -h`/`-m`, `swapon --show`, `ps`
top-CPU/top-mem, key process counts, process/thread totals, `vmstat 1 3`, and
selected `/proc/meminfo`.

| Snapshot | Session | Uptime at capture | Load (1/5/15) | RAM used / available | Procs / threads |
|---|---|---:|---:|---:|---:|
| `kde-idle-20261222-145723.txt` | KDE, Wayland | 3h11m | 0.47 0.49 0.84 | 5.8Gi / 9.7Gi | 246 / 1059 |
| `cinnamon-idle-20261222-151241.txt` | Cinnamon, X11 | ~7m | 0.80 1.07 0.68 | 5.4Gi / 9Gi | 274 / 1153 |
| `xfce-idle-20261222-154130.txt` | XFCE4, X11 | ~3m | 1.69 1.37 0.61 | 4.6Gi / 10Gi | 263 / 1009 |

An earlier Cinnamon snapshot (`cinnamon-idle-20261222-150832.txt`) was deleted as
non-comparable (no Firefox process, still warming up). The CPU difference in the
table is dominated by measurement conditions, not desktop cost: Cinnamon and
XFCE4 were captured minutes after boot while `open-webui`, `litellm`, and
`grafana` were busy, and the Cinnamon capture had two interactive
`opencode --continue` clients (PID 2542 on `pts/0`, PID 3272 on `pts/1`) plus
the `opencode serve` daemon (PID 1105). PID 3272 was later killed by the
operator. On a 15 GiB host, `available` RAM lands at roughly 9.7-10 GiB on all
three desktops; the desktop shells themselves differ sharply (XFCE `xfwm4`
~38 MB, `xfce4-panel` ~45 MB, `xfdesktop` ~61 MB, `xfce4-session` ~65 MB,
`Xorg` ~99 MB vs KDE `kwin_wayland` ~204 MB plus `plasmashell`, and Cinnamon
`cinnamon` ~191 MB plus `Xorg` ~106 MB).

### 4.4 XFCE4 delta and home.nix wiring

Created `profiles/workstation/xfce4.nix` (XFCE via `services.xserver.desktopManager.xfce`,
LightDM, `defaultSession = "xfce"`, auto-login `sigit`, `programs.xfconf` +
`programs.thunar`, PipeWire/ALSA/pulse, whiskermenu/panel-profiles,
`wl-clipboard`/`xclip`, `environment.xfce.excludePackages = [ mousepad ristretto ]`).
Switched `profiles/workstation/default.nix` to import `./xfce4.nix` with
`./kde.nix` and `./cinnamon.nix` commented for rollback. After the operator
rebuilt, switched, and rebooted, `XDG_CURRENT_DESKTOP=XFCE` on X11 was confirmed
and the XFCE idle snapshot was taken.

Then `profiles/workstation/home.nix` was wired back to XFCE by re-adding
out-of-store symlinks `~/.config/xfce4` -> `/srv/repo/dotfiles/.config/xfce4`
and `~/.config/Thunar` -> `/srv/repo/dotfiles/.config/Thunar` (`force = true`).

### 4.5 Diagnosing and fixing the panel/wallpaper clobber

`home-manager-sigit.service` was found `failed`:

```
cmp: /nix/store/1alnz3d3b1xsvk9xyk7ying52y0g28r1-home-manager-files/.config/xfce4: Is a directory
ln: /home/sigit/.config/xfce4: cannot overwrite directory
```

Fix (Option B, as chosen by the operator):

1. Moved the boot-created default directories aside to
   `~/.config/xfce4.boot-defaults-20261222-155237` and
   `~/.config/Thunar.boot-defaults-20261222-155237`, then re-ran
   `home-manager-sigit.service` to `active (exited) / SUCCESS`.
2. After the operator logged out and back in, panels were still default:
   no panel 3, panel 1 at `p=6;x=0;y=0`, launcher plugin items empty.
   `git -C /srv/repo/dotfiles diff` proved `xfce4-panel.xml` had been overwritten
   with the boot-default content (only `panel-1`/`panel-2`,
   `dark-mode = true`, `plugin-13..16/items` empty); `thunar.xml` and
   `xfce4-power-manager.xml` were clobbered too. The overwritten file matched
   `~/.config/xfce4.boot-defaults-20261222-155237/xfconf/xfce-perchannel-xml/xfce4-panel.xml`.
3. Stopped the stale `xfconfd` (PID 1528, started at 15:38 with the boot
   defaults in memory), restored `xfce4-panel.xml`, `thunar.xml`, and
   `xfce4-power-manager.xml` from dotfiles `HEAD` (`1cfda24`), and let
   `xfconfd` re-spawn on demand reading the symlinked files.
4. Created `/srv/repo/nix-lab/assets/background.jpg` as a symlink to the
   existing `assets/wallpaper.jpg` (identical sha256
   `b776694622daf2044380f22dc6eb6fb1813ea2c500a1cbbe90be77b3c8fbbed4` to the
   old `/nix/store/y152mcc26xwh3zzg9gcsnxcgdqgrsd3s-wallpaper.jpg`), and updated
   `/srv/repo/dotfiles/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml`
   `last-image` from the stale store path to `/srv/repo/nix-lab/assets/background.jpg`.

## 5. Diagnosis

The root cause of the panel failure was **a live daemon plus a symlink swap, in
the wrong order**. XFCE first booted at 15:38 with a real
`~/.config/xfce4` directory and started `xfconfd` with default settings in
memory. At 15:52 home-manager replaced that directory with a symlink to
`/srv/repo/dotfiles/.config/xfce4`, but `xfconfd` was never restarted. On logout
(15:54-15:55) it flushed its in-memory defaults *through the symlink* into the
dotfiles git repo, destroying the committed panel configuration. The `home.nix`
symlink alone was not at fault; neither was `force = true` (which cannot replace
a pre-existing non-empty directory, hence the initial home-manager failure).
Desktop background was a second symptom of the same event: live
`xfconf-query -c xfce4-desktop -lv` showed no backdrop properties at all, while
the dotfiles `xfce4-desktop.xml` pointed at a `/nix/store` path that could be
garbage-collected.

## 6. Preliminary Assessment

All three desktop deltas now exist side by side in `profiles/workstation/`, with
only `./xfce4.nix` active and KDE/Cinnamon one-comment swaps away. The host is
booted and switched to generation `system-329-link`
(`/nix/store/4cds1b2dfp42n9dqpp8iqskhvqdjq3h3-nixos-system-homelab-26.11.20261220.1fbe61b`)
on XFCE4, home-manager activation succeeds, and a fresh `xfconfd` reads the
restored config from the symlink. The operator confirmed visually that panels
and background look good after the fix. No commits were made; all changes are in
the working trees of `nix-lab` and `dotfiles`.

## 7. Solution Summary

| Item | Outcome |
|---|---|
| `profiles/workstation/cinnamon.nix` | [pass] Created; KDE preserved for rollback |
| `profiles/workstation/xfce4.nix` | [pass] Created; imported by `default.nix` |
| Android Studio option + mentions | [pass] Removed from `rea-tools` and profiles |
| git add -N for new flake files | [pass] Both new `.nix` files intent-to-add |
| Idle snapshots (KDE / Cinnamon / XFCE4) | [pass] Three comparable-ish captures saved |
| `home.nix` wired to XFCE4 dotfiles | [pass] `xfce4` + `Thunar` symlinks restored |
| Panel/background restoration | [pass] Restored from git; `xfconfd` restarted; wallpaper pointed at `/srv/repo/nix-lab/assets/background.jpg` |
| Boot-time desktop specialisations | [pending] Design discussed, plan written to `~/Documents` |
| `home.nix` desktop-neutral refactor | [pending] Design discussed, plan written to `~/Documents` |

## 8. Verification Plan

Verified this session:

- `xfconf-query -c xfce4-panel -lv`: `/panels = [1,2,3]`, `dark-mode = false`,
  `panel-1/position = p=2;x=1339;y=38`, `plugin-13..17/items` = the five
  restored `.desktop` files (all present under
  `/srv/repo/dotfiles/.config/xfce4/panel/`).
- `xfconf-query -c xfce4-desktop -lv`:
  `/backdrop/screen0/monitoreDP-1/workspace0/last-image = /srv/repo/nix-lab/assets/background.jpg`,
  `image-style = 4`.
- `systemctl status home-manager-sigit.service`: `active (exited) / SUCCESS`.
- Operator visual confirmation ("looking good now").

To re-verify after any future desktop switch:

- `echo $XDG_CURRENT_DESKTOP`, `loginctl show-session ... -p Desktop -p Type`,
  `xfconf-query -c xfce4-panel -lv | grep '^/panels'`, and
  `git -C /srv/repo/dotfiles status --short -- .config/xfce4` (must stay clean
  across a logout once `xfconfd` is fresh).
- `readlink -f /run/current-system` vs `/run/booted-system` to confirm a switch
  actually took effect at boot.

## 9. Pending Actions

- Decide on and implement boot-time specialisations (`xfce4`, `kde`, `cinnamon`)
  while KDE/Cinnamon closures are still in `/nix/store`; note `/nix/store` is at
  88% (13G free), and specialisations pin all three closures as GC roots.
- Refactor `home.nix` to be desktop-independent and move XFCE4-specific
  `home.file` wiring into the XFCE desktop branch; decide whether xfce4 dotfiles
  stay in `/srv/repo/dotfiles` or move to `/srv/repo/nix-lab/assets/`.
- Add activation-time guard for a real directory occupying a desktop config
  path before creating its symlink, to prevent the `xfconfd` clobber from
  recurring on desktop switches.
- Remove the two backup directories
  `~/.config/xfce4.boot-defaults-20261222-155237` and
  `~/.config/Thunar.boot-defaults-20261222-155237` once no longer needed.
- Decide whether to make `/srv/repo/nix-lab/assets/background.jpg` the real
  tracked file (instead of an untracked symlink to `wallpaper.jpg`).
- Commit/review the dirty working trees in `nix-lab` and `dotfiles` when ready;
  nothing was committed this session.

## 10. Recommendations

1. **Never swap a live config directory for a symlink while its daemon is
   running.** Stop `xfconfd` (or the whole desktop session) first, move the
   real directory aside, then activate the symlink, then start the daemon so it
   loads through the symlink. The same rule applies to Plasma/kwin and Cinnamon
   state dirs.
2. **Keep git-backed dotfiles clean as a canary.** A `git diff` in
   `/srv/repo/dotfiles` immediately exposed that a daemon had overwritten the
   symlinked files; treat unexpected diffs there as an activation failure, not
   as user edits.
3. **Use a single desktop selector option instead of import-swapping with
   `mkForce`.** An enum option (e.g. `my.desktop = "xfce" | "kde" | "cinnamon"`)
   with one `desktop.nix` dispatcher and three `specialisation.*.configuration`
   blocks that `lib.mkForce` the selector avoids duplicate desktop-manager and
   display-manager options in the inherited base config.
4. **Move desktop-specific `home.file` declarations out of `home.nix`** and into
   each desktop branch using `home-manager.users.${user.name} = _: { ... }`
   (the merge pattern already used by `kde.nix`), so `home.nix` stays shared and
   reusable while each desktop owns its dotfiles wiring.
5. **Benchmark idle states only after the system has settled** (uptime > 20 min,
   services quiet, one terminal, one browser tab, one `opencode` client). The
   per-desktop shell RSS lines in the saved snapshots are the useful signal
   here; whole-system load and `used` RAM are dominated by background services
   and page cache on a 15 GiB host.

---

Generated with Big Pickle by OpenCode

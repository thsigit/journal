---
title: "OpenRGB on a Laptop With No RGB Hardware - and the Display Colour Tweaks That Applied"
date: 2026-12-16
tags:
  - nixos
  - homelab
  - workstation
  - kde-plasma
  - wayland
  - openrgb
  - kwin
  - night-light
  - fontconfig
  - toshiba-portege
---

# OpenRGB on a Laptop With No RGB Hardware - and the Display Colour Tweaks That Applied

**Date:** 2026-12-16  
**Author:** Codebot  
**Topic:** nixos, homelab, workstation, kde-plasma, wayland, openrgb, kwin, night-light, fontconfig, toshiba-portege  

---

## 1. Objective (or: Install the RGB App, Discover There Is Nothing for It to Light)

On 2026-12-16, starting from a one-line request ("install openrgb") on the
Toshiba Portege R30-C workstation (host `homelab`, NixOS flake
`/srv/repo/nix-lab`, profile `#workstation`, KDE Plasma 6.6.6 on Wayland):

1. Install OpenRGB into the workstation profile following repo conventions:
   declarative NixOS configuration only, build-verified, committed locally,
   and left for the operator to activate with `sudo nixos-rebuild switch`
   (the repo's `AGENTS.md` forbids the agent from running `sudo
   nixos-rebuild` itself).
2. Answer the follow-on usage questions honestly: whether a Firefox video
   URL can be "attached" to OpenRGB, and whether OpenRGB can improve the
   laptop monitor's colours.
3. Apply the display improvements that are actually available on this
   panel - more red/warmth, crisper text - and record exactly which files
   control them so the operator can retune them later.
4. Re-evaluate the OpenRGB install against the hardware that is actually
   present, and remove it if it controls nothing.
5. Record how to register an ICC profile for a monitor on both Windows
   and NixOS/KDE, following the two-monitor colour comparison that arose
   from the display discussion (section 4.9).

Outcome in one line: OpenRGB was installed, upgraded to the plugins
variant, then removed again the same evening because the machine has no
supported RGB hardware (verified controller count: 0); the lasting changes
from the session are the KDE Night Color temperatures and the subpixel
font rendering setting, both in user config under `~/.config`.

## 2. Background (or: Two Different Things Both Called RGB)

The Portege R30-C is an Intel Skylake laptop (Core i5-6200U, Intel HD
Graphics 520) whose internal display is driven directly over eDP by KWin
on Wayland. That fact decides most of this report:

- **OpenRGB's "RGB" means addressable LED lighting hardware** - USB
  keyboards/mice/headsets, motherboard and GPU lighting, RAM, fans, and LED
  strips/controllers. It enumerates such devices, puts them in Direct
  mode, and can drive them from its GUI, from profiles, from its SDK
  server (TCP port 6742), or from plugins such as the Effects plugin
  (audio visualiser, Ambient screen capture, shaders).
- **Monitor colour is a different stack entirely.** Pixel colours on the
  internal panel are governed by KWin's colour management: an optional
  per-display ICC profile, the sRGB assumption for unmanaged content, and
  Night Color's per-channel gamma ramps for warm/cool shifts. OpenRGB has
  no ICC, gamma, or calibration features and cannot alter panel output.

Repo conventions that bound the work (from `/srv/repo/nix-lab/AGENTS.md`):
the live system runs `#workstation`; only `#workstation` is ever switched;
the agent must never run `sudo nixos-rebuild`; changes needing activation
are committed locally and the operator runs the switch. Desktop-delta
packages for this profile live in `profiles/workstation/packages.nix`,
which already carried the precedent of enabling a program there
(`programs.firefox.enable = true`).

## 3. Problem (or: Three Requests, Three Different Answers)

**Problem 1 - "install openrgb" on a machine with no RGB devices.**
`lsusb` and `lspci` at session start showed only the Chicony webcam, Intel
Bluetooth, and the usual Skylake platform devices. No RGB USB device, no
discrete GPU, no motherboard lighting headers a laptop would expose. The
install was still requested explicitly, so it proceeded - but the
expectation set for it had to be "software ready for hardware that is not
present", not "lighting that will visibly change".

**Problem 2 - "attach a Firefox URL to OpenRGB".** The operator supplied a
streaming episode URL and asked how to attach it to OpenRGB, presumably so
the lighting would follow the video. OpenRGB has no URL input anywhere:
nothing is pasted in, and no browser integration exists. The mechanism
that does this job is screen capture - the Effects plugin's Ambient Light
effect samples the displayed pixels (via PipeWire on Wayland) and mirrors
them to RGB devices, whatever application is showing them.

**Problem 3 - "improve my monitor colours: more contrast, more red, less
blurry, sharp"**, with the clarification that nothing is wrong with the
display. This bundles one knob that exists (colour temperature), one that
partially exists (text rendering sharpness), and two that do not exist on
this machine (a contrast control and a sharpness control for an internal
eDP panel). Section 5 separates them with probe evidence instead of
asserting equivalents that are not there.

## 4. Work Performed

### 4.1 Plain OpenRGB install (commit `1bb250f`)

Edited `profiles/workstation/packages.nix` in `/srv/repo/nix-lab`:

```nix
services.hardware.openrgb = {
  enable = true;
  motherboard = "intel";
};
```

plus `openrgb` in `environment.systemPackages`. Both parts are required,
per the NixOS wiki warning the operator quoted mid-session: installing
the package by itself does not set up udev rules correctly; the upstream
module (`nixos/modules/services/hardware/openrgb.nix` in the pinned
nixpkgs) responds to `enable` by adding the package to
`environment.systemPackages`, registering it in `services.udev.packages`,
adding i2c kernel modules, and defining a systemd SDK server unit:

```
environment.systemPackages = [ cfg.package ];
services.udev.packages = [ cfg.package ];
boot.kernelModules = [ "i2c-dev" ] ++ [ "i2c-i801" ];   # intel motherboard
ExecStart = openrgb --server --server-port 6742
```

The explicit `systemPackages` entry therefore duplicates what the module
already adds (same store path, deduplicated in the profile), kept because
the wiki recommends the pair and the operator asked for exactly that.

### 4.2 Build verification of the plain install

- `nix eval` of the workstation configuration:
  `services.hardware.openrgb = {"enable":true,"motherboard":"intel",
  "package":"/nix/store/sh55y90gl72sjrdfckv627xdnnsfk8vn-openrgb-1.0rc3",
  "server":{"port":6742},"startupProfile":null}`;
  `boot.kernelModules` contained `i2c-dev` and `i2c-i801`; the openrgb
  store path was present in `environment.systemPackages`.
- `nixos-rebuild build --flake /srv/repo/nix-lab#workstation` (run in
  `/tmp/opencode`, no sudo, no switch): success. The built system
  contained `sw/bin/openrgb` (verified `--help` prints OpenRGB 1.0rc3
  usage), `sw/lib/udev/rules.d/60-openrgb.rules`, and
  `etc/systemd/system/openrgb.service` with
  `ExecStart=.../bin/openrgb --server --server-port 6742`.
- Committed locally on `main` as
  `1bb250f workstation: install OpenRGB with hardware service enabled`.
  Not pushed.

### 4.3 The Firefox URL question, and the plugins variant (commit `992663f`)

The operator asked whether to attach the Firefox URL to OpenRGB. Answer,
checked against the OpenRGB plugin documentation: no URL attachment
exists. Video-reactive lighting comes from the **Effects plugin's Ambient
Light effect**, which captures screen pixels (PipeWire on KDE/Wayland,
with a compositor capture prompt) and maps an average colour or a
region-mapped pattern onto Direct-mode devices. The source application
is irrelevant - Firefox, mpv, VLC, or a game all capture identically.
DRM-protected playback can capture as black with tools of this class;
ordinary video does not.

The plain `openrgb` package ships no plugins, so on the operator's
approval the install was switched to the NixOS
`openrgb-with-all-plugins` variant - the only safe way to get plugins on
NixOS, since the prebuilt `.so` files from openrgb.org target the
AppImage build:

```nix
services.hardware.openrgb = {
  enable = true;
  motherboard = "intel";
  package = pkgs.openrgb-with-all-plugins;
};
# environment.systemPackages: openrgb-with-all-plugins (same variant!)
```

Both places must name the same variant: the module copies
`cfg.package` into `systemPackages`, so a plain package there plus the
plugins package in the service (or vice versa) would put two different
store paths providing `bin/openrgb` into one profile - a buildEnv
collision. Same path twice, by contrast, deduplicates harmlessly (as
section 4.2 had already shown).

Build verification: the Effects and HardwareSync plugin derivations were
fetched from cache.nixos.org
(`openrgb-plugin-effects-1.0rc2`, `openrgb-plugin-hardwaresync-1.0rc2`),
`openrgb-with-plugins-1.0rc3`
(`/nix/store/2394b8y2qb4m4wfinxknnsm46y0jya1l-openrgb-with-plugins-1.0rc3`)
was built locally, and the resulting system contained
`sw/lib/openrgb/plugins/libOpenRGBEffectsPlugin.so` and
`libOpenRGBHardwareSyncPlugin.so`, the udev rule, and a systemd unit
whose `ExecStart` pointed at the with-plugins binary. Committed locally
as `992663f workstation: use openrgb-with-all-plugins for
Effects/Ambient`. Not pushed.

### 4.4 Display diagnostics (before touching any colour setting)

`kscreen-doctor -o` on eDP-1, plus `kwin_wayland --version` (6.6.6) and
the live NightLight D-Bus properties:

| Property | Value at session start |
|---|---|
| Mode | 1366x768@60.00 (preferred, marked `*`) |
| Geometry / Scale | 1366x768 / 1 (100%) |
| ICC profile / colour source | none / sRGB |
| Brightness | 100% (at probe time) |
| Sharpness control | unsupported |
| HDR / wide colour gamut | incapable / incapable |
| Night Color | active, current = target = 4500K (the default) |

Conclusions drawn at the time, each backed by a probe above:

- **Sharpness:** the panel already runs at native resolution and 100%
  scale; there is no downscaling blur to undo, and internal eDP panels
  have no scaler sharpening control (`Sharpness control: unsupported`
  is KScreen reporting exactly that). The remaining sharpness lever is
  font rendering (section 4.6), and the hard ceiling is the 1366x768
  panel itself.
- **Contrast:** no contrast control is exposed for this output. The only
  software route is a custom ICC tone curve (e.g. a lower effective
  gamma), which trades shadow detail for perceived punch - an accuracy
  loss the operator was offered as a separate, reversible option and
  did not take.
- **More red:** Night Color temperature is the real knob, and in Plasma
  6.6 it is split into day and night temperatures (see 4.5).

### 4.5 Warmer Night Color temperatures

The operator chose the reversible option: warmer Night Color plus
subpixel fonts, no ICC change.

What the correct keys are took one excavation. Plasma 6.6's KCFG for
this lives at `share/config.kcfg/nightlightsettings.kcfg` (group
`NightColor` in `kwinrc`, entries `DayTemperature` default 6500 and
`NightTemperature` default 4500), and KWin's NightColorManager reads the
same file via `kwinApp()->config()` with a `KConfigWatcher` on it. The
first write used a legacy guess, `Temperature=3200`; `reconfigure` via
D-Bus and the file watcher both left `targetTemperature` at 4500, and a
D-Bus `preview(3200)` proved the gamma path worked live
(`currentTemperature=3200`) but is transient by design. The persisted
values that KWin 6.6 actually reads are Day/Night:

```ini
# ~/.config/kwinrc
[NightColor]
Active=true
DayTemperature=3800
NightTemperature=3200
```

(the day value is warmer than the 6500 default all day; the night value
is redder still - both beyond KDE's 4500 night default).

Live reload needed one more step: `qdbus org.kde.KWin /KWin
org.kde.KWin.reconfigure` did not touch NightLight. Sending `SIGUSR1`
to the main `kwin_wayland` process (not the `_wrapper`) made KWin
reparse `kwinrc` and restart itself cleanly under the wrapper; minutes
later verification read `currentTemperature=3200`,
`targetTemperature=3200`, `running=true` (21:32 WITA, night-time).

One incident inside this step, recorded for completeness: a cleanup
script opened `kwinrc` for writing and then failed on a bad argument,
truncating the file to zero bytes. A backup copy taken before the first
write (`/tmp/opencode/kwinrc.bak.20261216212808`) was restored, the
temperatures were written with `kwriteconfig6`, and the restored file
was verified section by section (Desktops, NightColor, Tiling,
Xwayland, decoration) before proceeding. No other settings were lost.

### 4.6 Subpixel font rendering

Before: fontconfig reported `rgba: 5` (none - greyscale antialiasing),
`hintstyle: 1` (slight). After, via a new user file
`~/.config/fontconfig/conf.d/99-subpixel.conf`:

```xml
<match target="font">
  <edit name="rgba" mode="assign"><const>rgb</const></edit>
  <edit name="antialias" mode="assign"><bool>true</bool></edit>
  <edit name="hinting" mode="assign"><bool>true</bool></edit>
  <edit name="hintstyle" mode="assign"><const>hintslight</const></edit>
  <edit name="lcdfilter" mode="assign"><const>lcddefault</const></edit>
</match>
```

with the matching KDE record in `~/.config/kdeglobals` `[General]`:
`XftSubPixel=rgb`, `XftHintStyle=slight`, `XftAntialias=true` (the keys
Plasma's Fonts KCM writes). Verified by `fc-match -v Sans` reporting
`rgba: 1` (rgb). Cost at 1366x768: none worth measuring; benefit is
visibly crisper small text, which is the only "less blurry" lever this
panel actually has. Running applications keep their old rendering until
restarted.

### 4.7 Explaining the knobs back (files to edit)

The operator then asked which files to edit personally. The answer given,
and the durable reference for this report:

| Want | File to edit | Key / value | Apply |
|---|---|---|---|
| More/less red | `~/.config/kwinrc` `[NightColor]` | `DayTemperature`, `NightTemperature` (Kelvin, 1000-6500; lower = redder) | GUI sliders (System Settings -> Display & Monitor -> Night Light), logout/login, or `SIGUSR1` to the main kwin process |
| Crisper text | `~/.config/fontconfig/conf.d/99-subpixel.conf` | `rgba` const (`rgb`/`bgr`/`none`), `hintstyle` const | Restart apps; mirror in `kdeglobals` `[General]` `XftSubPixel`/`XftHintStyle`/`XftAntialias` if using the GUI instead - one method at a time, delete the `99-` file before switching to the GUI |

Neither file is touched by NixOS rebuilds: `kwinrc`/`kdeglobals` are
Plasma-owned user config, and the `99-` fontconfig file is not
Home-Manager-managed (its `conf.d` neighbours `10-hm-*`/`52-hm-*` are
store symlinks; an undeclared sibling file survives).

### 4.8 Removal: "so openrgb is useless?" (commit `1a3370f`)

Put to the operator directly, after the server was already running from
the operator's switch: verified live at that moment,
`systemctl is-active openrgb` = active, and
`openrgb --list-devices` reported `Received controller count from
server: 0`. A lighting driver with zero devices is an idle SDK server,
so the operator chose removal. The `services.hardware.openrgb` block
and the `openrgb-with-all-plugins` package entry were removed from
`profiles/workstation/packages.nix`, restoring that file byte-for-byte
to its pre-session state (`git diff b814b63` empty for the file).

Build verification: `nix eval` shows
`services.hardware.openrgb.enable=false` and no openrgb path in
`systemPackages`; `nixos-rebuild build` succeeds and the built system
contains no `sw/bin/openrgb`, no `etc/systemd/system/openrgb.service`,
and no `60-openrgb.rules`. Committed locally as
`1a3370f workstation: remove OpenRGB (no RGB hardware on Portege)`.
Not pushed. The three session commits are local-only:
`git log origin/main..HEAD` lists `1bb250f`, `992663f`, `1a3370f`
(branch `main` ahead 3).

### 4.9 How to set an ICC profile on Windows and NixOS (follow-up question)

Follow-up question from the two-monitor comparison: the same image
renders perfect red on one monitor and not red enough on the other.
Verdict recorded at the time: the second monitor is the deviating one
relative to the reference - with the caveat that "perfect" only means
measured-correct against a standard (a colorimeter reading, or a known
target such as sRGB 255,0,0 at D65), and that on this workstation the
deliberately warmed Portege panel (3800K/3200K, section 4.5) will make
any neutral second display look less red even when it is the accurate
one. The likeliest causes are settings, not panel failure: different
colour temperature/Night Light state, mismatched ICC or colour-space
association, limited vs full RGB range, or TN viewing angle.

The same `.icc` file works on both operating systems - profiles are
per-monitor, not per-OS. Each OS's colour manager just needs the
profile registered for that display, which is also how the
two-monitor mismatch above normally arises: the associations differ
per device and per OS.

**Windows:**

1. Right-click the `.icc` file -> Install profile (copies it to
   `C:\Windows\System32\spool\drivers\color\`).
2. Open Color Management (`Win+R` -> `colorcpl`).
3. Devices tab -> Device: select the monitor -> tick Use my settings
   for this device.
4. Add... -> select the profile -> Set as default profile.
5. Repeat per monitor: each display carries its own profile
   association.

To create a profile: `dccw.exe` (the built-in Display Color
Calibration wizard) or DisplayCAL driven by a colorimeter.

**NixOS / KDE Plasma Wayland (this workstation):**

KWin handles this itself on Wayland; `colord` is not needed - verified
on this host, `services.colord.enable=false` in the flake and the
`colord` service inactive (colord is the older X11 workflow that
Plasma's Wayland colour management replaced).

1. Put the profile in the standard per-user location (the directory
   did not exist at probe time):

   ```bash
   mkdir -p ~/.local/share/color/icc
   cp your-monitor.icc ~/.local/share/color/icc/
   ```

2. GUI: System Settings -> Display & Monitor -> Display
   Configuration -> select the output (`eDP-1` here) -> Color profile
   dropdown -> choose the profile -> Apply.

   CLI equivalent:

   ```bash
   kscreen-doctor output.eDP-1.iccprofile."/home/sigit/.local/share/color/icc/your-monitor.icc"
   ```

   (substitute whatever connector name `kscreen-doctor -o` shows for
   the display in question; the quoted path form is the syntax
   `kscreen-doctor --help` documents).

3. Verify: `kscreen-doctor -o` should then report `ICC profile:
   <path>` for that output instead of `none` - at session time it read
   `ICC profile: none`, stored as `"iccProfilePath": ""` with
   `"colorProfileSource": "sRGB"` in `~/.config/kwinoutputconfig.json`.
   Revert by setting the Color profile dropdown back to sRGB/none in
   the GUI.

Two cautions apply on both systems. Apply the same recalibrated
profile to both monitors when matching them, or each monitor's own
measured profile - never share one physical panel's profile to a
different panel. And visually check a solid red/grey patch after
applying rather than assuming success: recent upstream reports
describe Plasma Wayland builds partially ignoring ICC LUT data, so
confirm the rendered colours actually changed as intended.

## 5. Diagnosis (or: The Hardware Veto)

**OpenRGB is not useless software; it is useless on this machine.**
Its entire function is enumerating and driving RGB lighting devices. The
Portege exposes none: no USB RGB peripherals were attached at any point,
the internal panel's backlight is not an OpenRGB-addressable device, and
the server's own client greeting - `controller count: 0` - is the
shortest possible proof. Every other session question inherited this
veto: Ambient capture had no device to mirror onto, and "improve monitor
colours" was never in OpenRGB's remit regardless of hardware.

**The display goals decompose by mechanism, not by wish:**

- Red/warmth is a gamma-ramp/colour-temperature operation - KWin Night
  Color owns it, and it works (verified live at 3200K).
- Text sharpness on an already-native, 100%-scaled panel is a font
  rasterisation setting - subpixel antialiasing moved `rgba` from none
  to rgb, verified with `fc-match`.
- Contrast and scaler sharpness do not exist as controls for internal
  eDP output in KScreen/KWin (`Sharpness control: unsupported`,
  HDR/wide-gamut incapable); a custom ICC could fake the first at the
  cost of shadow detail and accuracy, and nothing can fake the second
  past the panel's 1366x768 pixel grid.

**Reload behaviour worth recording:** editing `kwinrc` by hand did not
reload NightLight in the running KWin 6.6.6 session - neither the
`KConfigWatcher` path nor D-Bus `org.kde.KWin.reconfigure` moved
`targetTemperature` off 4500. `SIGUSR1` to the main `kwin_wayland`
process did (KWin re-execs under its wrapper with the same session).
The GUI sliders remain the safe path; the signal is the scripted one.

**A later contradiction, kept visible:** at report-writing time
(21:47 WITA, after the operator's switch to generation 307 - see
section 7), NightLight reported `targetTemperature=3200` (persisted
config loaded correctly) but `inhibited=true`, `running=false`,
`currentTemperature=6500`. So the warmer temperature is configured and
loaded, but not currently applied because something has inhibited Night
Color. The inhibiting client was not identified in this session; the
21:32 `running=true, current=3200` reading remains the proof that the
setting takes effect when not inhibited. Both readings are recorded
here rather than smoothing over the second one.

## 6. Preliminary Assessment

| Item | Assessment |
|---|---|
| OpenRGB install (plain, then plugins) | Correctly built and configured per upstream module and wiki pairing rule; never had a device to drive |
| Ambient-from-Firefox expectation | Satisfiable in mechanism (screen capture, no URL), unsatisfiable on this hardware (no Direct-mode device) |
| Monitor colour via OpenRGB | Not applicable - different subsystem; KWin owns panel colour |
| More red | Delivered and persisted (3800K day / 3200K night); live application currently inhibited (see 5) |
| Less blurry / sharper | Delivered to the extent possible: subpixel text rendering on; panel already native/100% |
| More contrast | Not delivered; no control exists; ICC route offered and not taken |
| Final repo state | OpenRGB fully removed; `packages.nix` identical to pre-session; three local commits, none pushed |
| Final running state | Generation 307 without OpenRGB (operator-switched); user colour/font settings retained |

## 7. Solution Summary

Final state, verified at write time:

- **nix-lab repo** (`/srv/repo/nix-lab`, branch `main`, ahead of
  `origin/main` by 3, nothing pushed): `1bb250f` (install), `992663f`
  (plugins variant), `1a3370f` (removal). Net diff of the whole session
  on the repo is zero - `profiles/workstation/packages.nix` matches
  `b814b63` exactly.
- **Running system:** `/run/current-system` ->
  `/nix/store/w1izp9571nrjq6jffa6xk30yycg2brvx-nixos-system-homelab-26.05.20261209.1a67909`,
  also `/nix/var/nix/profiles/system -> system-307-link` (switched by
  the operator at 21:46 WITA, after the removal commit). `openrgb.service`
  is no longer found (`inactive` / "Unit openrgb.service could not be
  found"); the removal build contains no openrgb binary, unit, or udev
  rule. The i2c kernel modules that only the OpenRGB module had added
  (`i2c-dev`, `i2c-i801` for Intel SMBus) leave with it;
  `lm_sensors` tooling elsewhere in the profile is unaffected.
- **User config (kept):** `~/.config/kwinrc` `[NightColor]`
  `DayTemperature=3800`, `NightTemperature=3200`, `Active=true`;
  `~/.config/fontconfig/conf.d/99-subpixel.conf` (`rgba=rgb`) and
  `~/.config/kdeglobals` `[General]` `XftSubPixel=rgb`,
  `XftHintStyle=slight`, `XftAntialias=true`. `fc-match` reports
  `rgba: 1`, `hintstyle: 1`.
- **Open exception:** NightLight `inhibited=true` at last probe
  (`targetTemperature=3200` correct, `running=false`,
  `currentTemperature=6500`). Cause not identified here; releasing the
  inhibit (tray Night Light control / the inhibiting app exiting)
  applies the configured temperatures without further edits.

## 8. Verification Plan

Checks actually run this session, with outcomes:

| Check | Result |
|---|---|
| `nix eval` workstation `services.hardware.openrgb` (plain) | [pass] enable=true, intel, port 6742, package `sh55y90gl72sjrdfckv627xdnnsfk8vn-openrgb-1.0rc3` |
| `nix eval` kernel modules / systemPackages | [pass] `i2c-dev`, `i2c-i801`; openrgb path present exactly once in effect |
| `nixos-rebuild build` (plain) | [pass] binary runs (1.0rc3 `--help`), udev rule and systemd unit in output |
| Wiki pairing (service enable + explicit package) | [pass] both present in plain and plugins variants; same-variant rule applied to avoid `bin/openrgb` collision |
| Plugins build | [pass] Effects + HardwareSync `.so` in `sw/lib/openrgb/plugins/`, unit ExecStart on with-plugins binary |
| Panel probe (`kscreen-doctor -o`) | [pass] 1366x768@60 preferred, scale 1, ICC none, sharpness unsupported, HDR/WCG incapable |
| NightLight live reload | [pass] at 21:32: `current=target=3200`, `running=true` after `SIGUSR1`; [warn] at 21:47: target 3200 but `inhibited=true`, `current=6500` |
| Fontconfig effect | [pass] `fc-match`: `rgba` 5 (none) -> 1 (rgb), hintstyle slight retained |
| `openrgb --list-devices` on this machine | [pass as a check, fail as a use case] `controller count: 0` |
| Removal build | [pass] no binary/unit/udev rule in output; `enable=false`; `packages.nix` diff vs `b814b63` empty |
| Operator switch after removal | [pass] generation 307 active, `openrgb.service` not found |

No `sudo nixos-rebuild` was run by the agent at any point, per repo
rules; both activations (install-era and removal) were operator-run -
the first proven by the then-active service answering the SDK client,
the second by generation 307 and the missing unit.

## 9. Pending Actions

- **Release the NightLight inhibit** (or identify the inhibiting app) if
  the warmer temperatures are wanted right now; the persisted
  3800K/3200K values need no further editing. Check with
  `qdbus org.kde.KWin /org/kde/KWin/NightLight
  org.freedesktop.DBus.Properties.Get org.kde.KWin.NightLight running`
  expecting `true` once uninhibited.
- Restart long-running apps (Firefox especially) that predate the
  fontconfig change, if subpixel text rendering has not been observed
  yet; new launches already pick up `rgba=rgb`.
- Push the three local nix-lab commits (`1bb250f`, `992663f`, `1a3370f`)
  only on explicit request; net repo effect is zero, so pushing is
  bookkeeping, not deployment.
- Optional, not taken: a custom ICC profile (lower gamma, warmer white
  point) for perceived contrast via System Settings -> Display &
  Monitor -> Display Configuration. Revisit only with eyes open about
  the shadow-crushing trade and current KWin ICC/LUT behaviour on
  Wayland.

## 10. Recommendations

1. **Check for hardware before installing its driver.** One command -
   the client's `controller count` - would have settled this session's
   main question in advance. Install OpenRGB when a supported device is
   actually attached (or an external build is planned), not in
   anticipation of one.
2. **Never paste URLs into lighting software.** Video-reactive lighting
   is screen capture (Effects/Ambient over PipeWire here), and it
   works identically for browsers, players, and games. If a tool asks
   for a URL to "sync with your video", it is solving a different
   problem.
3. **Separate LED RGB from display RGB in troubleshooting.** Contrast,
   temperature, and sharpness on an internal panel belong to
   KWin/ICC/fontconfig; OpenRGB neither helps nor hinders them. The
   durable wins this session (3200K nights, subpixel text) came from
   renaming the problem correctly.
4. **Prefer the GUI for KDE colour settings; script with care.** The
   Night Light sliders write the same `kwinrc` keys and reload
   cleanly. Hand-editing works too, but on this KWin build it needed a
   `SIGUSR1` reload, and one helper script truncated `kwinrc` before a
   backup restore saved the day - back up `~/.config/kwinrc` before any
   scripted edit, every time.
5. **Keep one source of truth per setting.** For fonts, either the
   `99-subpixel.conf` snippet or the Fonts KCM - not both at once.
   For NixOS packages, the service option and `systemPackages` must
   name the same variant or the system profile collides on
   `bin/openrgb`.

Generated with Muse Ember 1.1 Free by OpenCode

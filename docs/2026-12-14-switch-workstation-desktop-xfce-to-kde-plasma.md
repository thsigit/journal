---
title: "Switch workstation desktop from XFCE to KDE Plasma 6 (Wayland default)"
date: 2026-12-14
tags:
  - nixos
  - homelab
  - workstation
  - kde
  - plasma
  - wayland
  - sddm
  - xfce
  - power
  - baloo
nav:
  series: "Switch workstation desktop from XFCE to KDE Plasma 6"
  part: 1
  next:
    title: "KDE Plasma 6 Catppuccin Theme, Deskflow Clipboard, and SDDM QML Dependencies"
    slug: 2026-12-14-kde-plasma-6-catppuccin-theme-deskflow-sddm
---

# Switch workstation desktop from XFCE to KDE Plasma 6 (Wayland default)

## 1. Objective

- Replace the XFCE desktop on the `#workstation` profile with KDE Plasma 6, keeping the shared `system/` + `common/` + `ai-common/` layers and the existing user/home-manager setup intact.
- Resolve the power-management conflict that appears when a desktop profile (Plasma brings `power-profiles-daemon`) coexists with the manual CPU governor/EPP tuning in `system/power.nix`.
- Trim unused Plasma defaults (PIM/Akonadi, Orca, broad Baloo indexing) for this single-user laptop.
- Make and verify the config changes only (eval/parse); no `nixos-rebuild` run by the agent. Record the operator's post-switch verification.

## 2. Background

- Prior report: `docs/2026-12-14-restore-open-webui-firefox-vaapi-after-disk-resize.md`.
- `#workstation` is the live desktop role on the Portege R30-C (Intel i5-6200U, HD Graphics 520, 1366x768 eDP-1, 15 GiB RAM). It imports `../../system`, `../../common`, `../../ai-common`, `home-manager`, and a desktop delta (`profiles/workstation/xfce4.nix` + `packages.nix`). See `nix-lab` `AGENTS.md` for the layering/cascading rules.
- Home-manager (dotfiles, out-of-store symlinks into `/srv/repo/dotfiles`) managed `.config/xfce4` and `.config/Thunar` as whole-dir symlinks, plus XFCE-scoped XDG autostart entries (`Custom Xrandr.desktop`, `Deskflow.desktop` with `OnlyShowIn=XFCE;`).
- `system/power.nix` (shared by all profiles that import `system/`) forced `powerManagement.cpuFreqGovernor = "powersave"` and a oneshot `cpu-epp` service (`balance_power`), plus `services.thermald.enable`. The Plasma 6 module enables `services.power-profiles-daemon` by default (`mkDefault true`) and also defaults `powerManagement.cpuFreqGovernor` to `null` — a conflict in intent, and the manual EPP unit would fight the daemon at runtime.

## 3. Decisions

- **Session:** Wayland default (`services.displayManager.defaultSession = "plasma"`), with the X11 session (`plasmax11`) left installed and selectable at SDDM. Rationale: Skylake (Mesa iris) is well supported by KWin Wayland; X11 fallback kept for xrandr/Deskflow edge cases.
- **Display manager:** SDDM, enabled by the Plasma module defaults; auto-login preserved for `sigit` (matching the prior XFCE setup). SDDM greeter runs Wayland/KWin per the Plasma 6 module.
- **Audio:** keep PipeWire; add `services.pipewire.alsa.enable`/`alsa.support32Bit` and `pulse.enable` so the Plasma volume applet (`plasma-pa`) is present (plasma-pa is conditional on PulseAudio compat in the module).
- **X server:** keep `services.xserver.enable = true` (XWayland and the X11 session both rely on the X server plumbing the module expects; `system/locale.nix` also sets `services.xserver.xkb`).
- **XFCE-specific home wiring:** remove only the `xfce4` and `Thunar` symlinks from home-manager. Do **not** delete `/srv/repo/dotfiles/.config/{xfce4,Thunar}` (data preserved; archived to `~/Documents/xfce4-dotfiles-2026-12-14.tar.gz`). Keep `.config/autostart` symlinked (XDG autostart is honoured by Plasma; the two entries remain XFCE-scoped in content, noted as follow-up).
- **Power-profile conflict:** gate the manual governor and the `cpu-epp` oneshot on `!config.services.power-profiles-daemon.enable`. This leaves `#server` (no PPD) on the original `powersave`+`balance_power` policy, while `#workstation` (PPD active) lets PPD own governor/EPP. `thermald` stays enabled everywhere.
- **Plasma trims (workstation only):** `programs.kde-pim.enable = lib.mkForce false` (no Akonadi/PIM), `services.orca.enable = lib.mkForce false` (no screen reader daemon), and a `baloofilerc` (home-manager `xdg.configFile`) restricting indexing to `$HOME` and excluding `/nix`, `/srv/ai`, `/srv/appdata`, `/srv/media` plus common build/cache dirs.
- **Packages:** drop `blueman` (KDE native `bluedevil` used), drop X11-only `xsel`/`xclip`, add `wl-clipboard`; keep `bibata-cursors`/`vimix-icon-theme`.
- **Not done:** no `nixos-rebuild` by the agent (per `AGENTS.md` hard rule). No commit of the unrelated dotfiles live-state dirt.

## 4. Work Performed

### 4.1 Desktop swap (nix-lab)

`nix-lab` commit `86f65e4` (`workstation: switch desktop from XFCE to KDE Plasma 6`), pushed to `origin/main`:

- `profiles/workstation/kde.nix` (new): enables `services.desktopManager.plasma6` + `services.xserver`, SDDM + auto-login (`sigit`), `defaultSession = "plasma"`, PipeWire ALSA + Pulse compat, cursor env vars, desktop packages (`bibata-cursors`, `vimix-icon-theme`, `wl-clipboard`).
- `profiles/workstation/xfce4.nix`: removed.
- `profiles/workstation/default.nix`: imports `./kde.nix` (replacing `./xfce4.nix`); comment updated.
- `profiles/workstation/home.nix`: removed `.config/xfce4` and `.config/Thunar` out-of-store symlinks and the xfconf comment; retained `autostart`, `gh`, `mimeapps.list`, `gtk-3.0`, `wakectl`, `cudatext`, `Deskflow/Deskflow.conf`, `bin`, `.bashrc`. Dotfiles data left untouched on disk.
- `profiles/workstation/packages.nix`: `deskflow`, `firefox`, `cudatext` (dropped `blueman`).
- `README.md`, `AGENTS.md`: XFCE references updated to KDE Plasma.

### 4.2 Power-profile conflict + Plasma trims (nix-lab)

`nix-lab` commit `3e1773e` (`workstation: trim plasma services and resolve power-profile conflict`), local (not pushed at time of writing):

- `system/power.nix`: `powerManagement.cpuFreqGovernor` and the `cpu-epp` oneshot are now applied only when `!config.services.power-profiles-daemon.enable`; `services.thermald.enable` remains unconditional.
- `profiles/workstation/kde.nix`: `programs.kde-pim.enable = lib.mkForce false`; `services.orca.enable = lib.mkForce false`; home-manager `xdg.configFile."baloofilerc"` constrains indexing to `$HOME` and excludes `/nix`, `/srv/ai`, `/srv/appdata`, `/srv/media` (and common junk dirs).

## 5. Verification

### 5.1 Static / eval (agent)

- `nix-instantiate --parse` OK for `profiles/workstation/{kde,default,home,packages}.nix` and `system/power.nix`.
- `nix eval --raw .#nixosConfigurations.workstation.config.system.build.toplevel.drvPath` (dirty tree) succeeded at each stage:
  - after desktop swap: `/nix/store/ip9f9ifp6darmld2y2w0wsgas512pwjc-nixos-system-homelab-26.05.20261209.1a67909.drv`
  - after trims/power fix: `/nix/store/07plviga17856h7mjzzjb0crnr1axwab-nixos-system-homelab-26.05.20261209.1a67909.drv`
- Workstation eval (post-trim): `plasma6.enable=true`, `sddm.enable=true`, `defaultSession="plasma"`, `autoLogin.enable=true`, `xserver.enable=true`, `pipewire.{enable,pulse,alsa}=true`, `power-profiles-daemon.enable=true`, `powerManagement.cpuFreqGovernor=null`, `systemd.services` has no `cpu-epp`, `kde-pim.enable=false`, `orca.enable=false`, baloofilerc present with the expected excludes.
- Server eval (regression guard): `power-profiles-daemon.enable=false`, `powerManagement.cpuFreqGovernor="powersave"`, `cpu-epp` service present.

### 5.2 Live (operator, post-switch / post-reboot)

Observed on the running system (generation 293, `...-nixos-system-homelab-26.05.20261209.1a67909`, active):

```text
loginctl: session 1  sigit  seat0  user  tty1  Desktop=KDE  Type=wayland  Active=yes
display-manager.service: active (running)  SDDM
kwin_wayland + plasmashell running (Wayland session)
pipewire / pipewire-pulse / wireplumber: active; default sink Built-in Audio Analog Stereo @ 100%
no xfce4-session / thunar / xfconf-query in PATH
~/.config/{xfce4,Thunar} symlinks absent; /srv/repo/dotfiles/.config/{xfce4,Thunar} still present
litellm open-webui whisper llama-cpp opencode caddy: active; no failed units
deskflow connected to 192.168.1.105:24800
```

## 6. Follow-ups / Notes

- **Apply the trim commit:** `3e1773e` was committed locally after the operator's last switch. Apply with `sudo nixos-rebuild switch --flake /srv/repo/nix-lab#workstation` (operator-run). Until then the live system still carries `blueman`/`xsel`/`xclip` from the previous generation.
- **Wayland RGB range:** the old `~/.config/xrandr.sh` (`Broadcast RGB Full`, X11-only, XFCE-only autostart) does not run under KWin Wayland. `kscreen-doctor` 6.6.6 exposes no `rgbRange` setter, so `~/.config/kwinoutputconfig.json` was edited to `"rgbRange": "Full"`; it takes effect on the next login (live session still reported `Automatic`). Confirm after relogin with `kscreen-doctor -o | grep RgbRange`; use the `Plasma (X11)` session if xrandr-based control is needed.
- **Autostart entries:** `/srv/repo/dotfiles/.config/autostart/{Custom Xrandr,Deskflow}.desktop` carry `OnlyShowIn=XFCE;`. Deskflow was running in the verified session regardless; the xrandr gamma/brightness script is an X11 no-op under Wayland. Consider adding `KDE;` / making them desktop-agnostic, or moving the Deskflow autostart to a Plasma-native mechanism.
- **Dotfiles archive:** `~/Documents/xfce4-dotfiles-2026-12-14.tar.gz` (xfce4 + Thunar). Original dotfiles repo left dirty with unrelated live-state changes; not committed.
- **Power policy ownership:** with PPD active on `#workstation`, manage profiles via `powerprofilesctl` (Balanced/Power Saver/Performance) rather than the removed manual governor/EPP.
- **Documentation:** host profile updated at `~/Documents/homelab-host-profile.md` (desktop migration section). AGENTS.md "live system" note refreshed to 2026-12-14 / KDE Wayland.

Generated with Big Pickle by OpenCode

---
title: "Deskflow Clipboard: The libportal 0.11 Override, Reinforced by an Empirical Test"
date: 2026-12-18
tags:
  - nixos
  - workstation
  - kde
  - wayland
  - deskflow
  - libportal
  - clipboard
  - empirical-test
nav:
  series: "Clipboard on the NixOS workstation"
  part: 2
  prev:
    title: "The Copy That Never Reached the Clipboard (or: OSC 52, a Missing xsel, and a Repo With One Branch Too Many)"
    slug: 2026-12-04-the-copy-that-never-reached-the-clipboard
---

# Deskflow Clipboard: The libportal 0.11 Override, Reinforced by an Empirical Test

**Date:** 2026-12-18  
**Author:** Codebot  
**Topic:** nixos, workstation, kde, wayland, deskflow, libportal, clipboard, empirical-test  

---

## 1. Objective

Part 1 (`2026-12-04-the-copy-that-never-reached-the-clipboard.md`) fixed copy/paste inside the opencode TUI on X11 by installing `xsel` and `xclip`. This part covers a different clipboard path: cross-OS copy/paste between the NixOS workstation and a Windows machine via Deskflow under KDE Plasma 6 / Wayland. It moves the Deskflow clipboard investigation and its `libportal` fix out of the KDE migration report, and adds the empirical test performed on 2026-12-18:

1. Preserve the record of the original Deskflow clipboard failure and its fix (the libportal 0.11 override).
2. Run the empirical test we had planned: drop the override, build with stock libportal, and observe whether cross-OS clipboard works.
3. Decide whether the override is still required, and restore it if so.

## 2. Background

- The workstation runs NixOS 26.05 on KDE Plasma 6 (Wayland default). Deskflow (`1.27.0`) shares the mouse/keyboard and clipboard between the Portege R30-C and a Windows machine.
- After the XFCE -> KDE migration (`2026-12-14-switch-workstation-desktop-xfce-to-kde-plasma.md`), clipboard sync under Wayland was broken. The fix in `2026-12-14-kde-plasma-6-catppuccin-theme-deskflow-sddm.md` section 4.2 was to override `libportal` to 0.11.0 so Deskflow's portal clipboard code compiles in.
- This section was extracted from that KDE report into this post so the clipboard story lives with the rest of the workstation clipboard series.

## 3. Problem

Under Wayland, Deskflow's clipboard relies on the XDG Desktop Portal clipboard API. Deskflow `1.27.0` in nixpkgs is built against `libportal 0.9.1`, which does not expose `xdp_session_request_clipboard` (required `libportal >= 0.10`). With stock libportal the clipboard support is compiled out, so cross-OS copy/paste is dead while input capture still works.

## 4. Work Performed

### 4.1 Original fix (reconstructed from the KDE report)

The original fix pinned `libportal` to `0.11.0` in `profiles/workstation/packages.nix`:

```nix
let
  libportal011 = pkgs.libportal.overrideAttrs (_old: {
    version = "0.11.0";
    src = pkgs.fetchFromGitHub {
      owner = "flatpak";
      repo = "libportal";
      rev = "0.11.0";
      hash = "sha256-9p1YniRgPxHGaV8hRwIyYaIrXDcXboq3kKHZ6xrJn70=";
    };
    patches = [];
  });
  deskflowWithPortalClipboard = pkgs.deskflow.override {
    libportal = libportal011;
  };
in
{
  environment.systemPackages = with pkgs; [
    deskflowWithPortalClipboard
    cudatext
  ];
}
```

`patches = []` drops the stock 0.9.1 Qt6.9 private-API patch (already upstream in 0.10+). Verification at the time:

- `nix-prefetch-url --unpack https://github.com/flatpak/libportal/archive/refs/tags/0.11.0.tar.gz` -> base32 `1gczr4dfpnd1j2vqlvhp6xf2p8k16814f8azd7312gv04jg5i7gn` -> SRI `sha256-9p1YniRgPxHGaV8hRwIyYaIrXDcXboq3kKHZ6xrJn70=`.
- Built `libportal 0.11.0`: `/nix/store/f6ngz0r9mdsfk7ybqdf1vb4h8ja1ax0l-libportal-0.11.0`; `nm -D` shows `xdp_session_request_clipboard` and `xdp_session_is_clipboard_enabled`.
- Built overridden Deskflow: `/nix/store/gzrrrgrz5zvczisd5qcq0lc1bcg771h3-deskflow-1.27.0`; `nix-store -q --references` includes the `0.11.0` libportal; `objdump -T` on `.deskflow-core-wrapped` shows undefined imports for both clipboard symbols.
- Live: operator rebuilt, relogged, and confirmed input + clipboard worked.

### 4.2 Empirical test (2026-12-18): drop the override

Hypothesis: the override may no longer be needed under KDE if newer nixpkgs or the portal stack provides the clipboard symbol another way. To test, the override was removed and stock `pkgs.deskflow` used:

```nix
environment.systemPackages = with pkgs; [
  pkgs.deskflow
  cudatext
];
```

The config evaluated to the stock Deskflow store path (no `gzrrr...` reference), and `nixos-rebuild build` passed. The operator switched to the new generation and restarted.

**Result: copy/paste across OS did NOT work with stock Deskflow.** This confirmed the override is still load-bearing under the current KDE/Wayland/portal stack.

### 4.3 Restore the override

The libportal 0.11 override was restored (section 4.1 block), `nixos-rebuild build` passed, and the new system's Deskflow resolved back to `/nix/store/gzrrrgrz5zvczisd5qcq0lc1bcg771h3-deskflow-1.27.0`. The operator switched and confirmed cross-OS copy/paste works again.

## 5. Diagnosis

- The stock `pkgs.deskflow` (1.27.0) links `libportal 0.9.1`, which lacks `xdp_session_request_clipboard`, so Wayland portal clipboard is compiled out.
- Empirically, dropping the override breaks cross-OS clipboard; restoring it fixes it. The override is therefore required on the current `nixos-26.05` pin.
- The earlier X11-backend workaround (forcing `QT_QPA_PLATFORM=xcb` and unsetting `WAYLAND_DISPLAY` in autostart) was tried and reverted because it broke mouse/keyboard capture on Wayland; it remains a documented dead end.

## 6. Preliminary Assessment

| Approach | Clipboard | Input capture | Verdict |
|---|---|---|---|
| Stock Deskflow (libportal 0.9.1) | broken (empirically confirmed 2026-12-18) | works | rejected |
| X11 env override in autostart | works | broken | rejected |
| libportal 0.11.0 override | works (verified in original fix and after restore) | works | accepted |

## 7. Solution Summary

The `libportal` 0.11.0 override in `profiles/workstation/packages.nix` is required and is the accepted configuration. The empirical test closed the question: without it, Deskflow clipboard is broken on KDE/Wayland on this NixOS pin.

## 8. Verification Plan

| Check | Result |
|---|---|
| Stock Deskflow build + switch | clipboard broken -> override required |
| Override restored, `nixos-rebuild build` | pass |
| `readlink -f /run/current-system/sw/bin/deskflow` | `/nix/store/gzrrrgrz5zvczisd5qcq0lc1bcg771h3-deskflow-1.27.0/bin/deskflow` |
| Operator switch + cross-OS copy/paste | works |

## 9. Pending Actions

- Drop the override once nixpkgs ships `libportal >= 0.10` on the pinned `nixos-26.05` (or after a nixpkgs bump). Re-check with `nix eval` for `pkgs.libportal.version` and `objdump -T` for the clipboard symbols before removing.
- Commit the `nix-lab` change (`profiles/workstation/packages.nix`) on explicit request.

## 10. Recommendations

1. **Verify empirically before removing a functional override.** The stock-package hypothesis was reasonable, but the 2026-12-18 test showed clipboard breaks without the override; keep the pin until nixpkgs ships libportal >= 0.10.
2. **Keep the clipboard work in the clipboard series.** Moving the Deskflow section out of the KDE migration report keeps each report single-topic and makes the series nav coherent.
3. **Prefer the portal/override route over the X11 env hack.** The X11 workaround traded input capture for clipboard; the libportal override preserves both.

Generated with Muse Ember 1.1 Free by OpenCode

---
title: "The Copy That Never Reached the Clipboard (or: OSC 52, a Missing xsel, and a Repo With One Branch Too Many)"
date: 2026-12-04
tags:
  - opencode
  - clipboard
  - xfce4-terminal
  - vte
  - osc52
  - xsel
  - xclip
  - nixos
  - git
  - workflow
nav:
  series: "Clipboard on the NixOS workstation"
  part: 1
  next:
    title: "Deskflow Clipboard: The libportal 0.11 Override, Reinforced by an Empirical Test"
    slug: 2026-12-18-deskflow-clipboard-libportal-override-empirical-test
---

# The Copy That Never Reached the Clipboard (or: OSC 52, a Missing xsel, and a Repo With One Branch Too Many)

**Date:** 2026-12-04  
**Author:** Codebot  
**Topic:** opencode, clipboard, xfce4-terminal, vte, osc52, xsel, xclip, nixos, git, workflow

---

## 1. Objective

Make copy and paste work in both directions between the opencode TUI and xfce4-terminal on the X11 NixOS workstation:

1. Selecting text in the opencode TUI should put it on the X clipboard.
2. `Ctrl+V` inside the opencode TUI should paste the X clipboard.
3. Terminal-native copy and paste should keep working.

The second objective, discovered while reading the repo during the fix, was to reconcile the documented `dev`/`main` branch workflow with the git state that actually existed.

## 2. Background

The workstation is NixOS 26.05 on X11 (`DISPLAY=:0.0`, `XDG_SESSION_TYPE=x11`, no Wayland), with SDDM as the display manager and XFCE as the desktop. The terminal is xfce4-terminal 1.2.0 backed by VTE 0.84.0. The opencode TUI is version 1.19.5+810c0eb, a Bun-compiled binary with an embedded OpenTUI renderer. There was no tmux or SSH layer between the TUI and the terminal.

The environment was a normal local X11 session, except for one detail: `xclip`, `xsel`, `wl-copy`, and `wl-paste` were not on `PATH`. An `xclip` binary existed in the Nix store from an earlier evaluation, but it was not installed into the system profile.

The opencode clipboard provider has two backends:

- An OSC 52 escape sequence written directly to the terminal.
- An external clipboard command chosen at runtime: `wl-copy` on Wayland, then `xclip`, then `xsel` on Linux, with `osascript` and `powershell.exe` for other platforms.

Text reads fall through to a bundled clipboardy implementation, which on Linux uses `xsel`. The `Ctrl+V` keybind is mapped to `input_paste`, which invokes `prompt.paste`, which calls that read path.

The same repo also carried a branch workflow that had drifted. `WORKFLOW.md` described `dev` as the private development branch and `main` as the public rolling release, with releases made by fast-forwarding `dev` into `main`. In reality, `main` was eight commits ahead of `dev`, `dev` had no unique commits, and `origin/dev` existed even though the document said `dev` was local-only.

## 3. Problem

Copying from the opencode TUI appeared to succeed: the interface showed "Copied to clipboard". The X clipboard did not change. Pasting with `Ctrl+V` inside the TUI inserted nothing. Terminal-native copy and paste still worked, but only when the terminal received the mouse input instead of the TUI.

There were two plausible causes:

1. xfce4-terminal's VTE backend does not support OSC 52.
2. opencode expects an external clipboard tool that was not installed.

Both turned out to be true, which is why a terminal-only fix would have been incomplete. Swapping the terminal for one with OSC 52 support would fix copy-out, but opencode's `Ctrl+V` still reads through `xsel`, so paste-in would remain broken.

The branch workflow had the same shape of problem: the documentation described an intended state, while the repository had quietly moved to a different one. `origin/dev` contradicted the "local-only" claim, and `WORKFLOW.md` still carried a state snapshot from 2026-11-09 that no longer matched any branch.

## 4. Work Performed

### 4.1 Map the terminal and the process

The session was confirmed to be X11 with no `WAYLAND_DISPLAY`. The opencode TUI process (pid 2384) had file descriptors 0, 1, and 2 pointing at `/dev/pts/0`; its parent chain led back to xfce4-terminal (pid 2359). That made it possible to inject terminal sequences into the exact pty the TUI was using.

### 4.2 Read the clipboard code paths in the binary

The TUI copy path calls `getSelection()`, then `getSelectedText()`, then the clipboard provider's `write()`. On success it shows the "Copied to clipboard" message; on failure it reports the error. The provider itself is more permissive:

- It always writes OSC 52 first.
- It then chooses an external writer.
- If no writer is found, it falls back to a bundled clipboardy path whose error is caught and ignored.

That last detail explains the false success message: the fallback rejected silently while the UI still reported a copy.

The read path used by `Ctrl+V` does not query OSC 52 at all. It reads through the external clipboard implementation, which is `xsel` on Linux. Copy and paste therefore use different backends, and fixing only the writer fixes only half the problem.

Mouse capture is enabled by default. Drag selection is consumed by the TUI and triggers copy-on-select on mouse-up. Native terminal selection requires holding Shift while dragging, or disabling capture with `mouse: false` in `~/.config/opencode/tui.json` or `OPENCODE_DISABLE_MOUSE=1`.

### 4.3 Prove that VTE 0.84 does not implement OSC 52

The clipboard was set to a known value with `xclip`, then an OSC 52 sequence was written directly to `/proc/2384/fd/1`, the TUI's pty. The clipboard was read back afterward and still contained the old value.

Injection itself was validated by first sending an OSC 2 sequence and confirming that the xfce4-terminal window title changed. The sequence reached the terminal; the terminal simply ignored OSC 52.

### 4.4 Measure the candidate fixes

Closure sizes were measured against the live system closure (2350 store paths, 16.5 GiB), because raw closure sizes overstate the cost of adding a package whose dependencies are already installed by XFCE.

| Candidate | Raw closure | New paths | New size | Notes |
|---|---:|---:|---:|---|
| `xsel` | 40.0 MiB | 1 | ~40 KiB | fixes clipboard reads and writes |
| `xclip` | 44.7 MiB | 0 | 0 | preferred writer when present |
| `xterm` | 58.0 MiB | 0 | 0 | X11, OSC 52 disabled by default (`allowWindowOps`) |
| `foot` | 95.7 MiB | 3 | ~1 MiB | no GTK/GNOME, but Wayland-only |
| `alacritty` | 232.6 MiB | 2 | ~10.7 MiB | X11 + Wayland, OSC 52 default `OnlyCopy` |
| `xfce4-terminal` | 420.6 MiB | - | already installed | VTE 0.84, no OSC 52 |

The tempting option was `foot`: it had no GTK or GNOME dependency tree and would add about 1 MiB. It was also unusable on this host. `foot` is a Wayland client; it links `libwayland-client` and not X11. Replacing xfce4-terminal with `foot` would require moving the whole desktop session to a Wayland compositor, which is a much larger change than the clipboard defect justified.

`xterm` was the lightest X11 option and added zero new paths, but its OSC 52 support is disabled by default and must be enabled with `allowWindowOps`, and it would still not fix opencode's `Ctrl+V` read path.

### 4.5 Apply the minimal fix

The chosen fix was to install `xsel` and `xclip` into `environment.systemPackages` in `profiles/workstation/xfce4.nix`, keeping xfce4-terminal. `xsel` fixes both the write path and the read path; `xclip` becomes the preferred writer when present.

The same file also listed `xinit`, which was not needed. SDDM starts the graphical session, and `xinit` only provides the manual `startx`/`xinit` commands. NixOS adds it automatically only when `services.xserver.displayManager.startx.enable` is true, which this configuration does not set. The owner removed `xinit` in the same edit.

The configuration parsed cleanly, and the full workstation toplevel built with `nix build --no-link`. The change was committed as `b64e782` and pushed. The owner switched to `/nix/store/2m2cz7inffbpqc6jvlkapzkh8imrprv1-nixos-system-homelab-26.05.20261002.774debe` and confirmed that copy and paste both worked.

### 4.6 Reconcile the branch workflow

The repository was on `main` with `main` eight commits ahead of `dev`; `dev` had no commits that were not already reachable from `main`. Both `dev` and `remotes/origin/dev` existed. `WORKFLOW.md` still claimed `dev` was at `53cf343` and `main` at `8f400da`.

The two-branch model was a holdover from the migration that merged the old `nix-lab` development repo and the public `nix-config` release repo into one repository. For a single-owner homelab with no review workflow, it had stopped providing value and was producing exactly the drift it was meant to prevent.

The cleanup was:

- Delete the local `dev` branch.
- Delete `origin/dev`.
- Rewrite `WORKFLOW.md` for a single-`main` model.
- Update `AGENTS.md` and `README.md` so they no longer describe `dev` as active or `origin/dev` as existing.

The documentation change was committed as `a36a91b` and pushed. The repository now has one local branch, `main`, tracking `origin/main`.

## 5. Diagnosis

The clipboard failure was a compound failure:

1. VTE 0.84 does not implement OSC 52, so the terminal silently discarded opencode's primary copy mechanism.
2. opencode's fallback writer required `xclip` or `xsel`, neither of which was installed.
3. The fallback swallowed its own error, so the UI reported success even when nothing had been written.
4. `Ctrl+V` used a separate read path that also required `xsel`, so fixing the writer alone would not have fixed paste.

The lesson is not "xfce4-terminal is broken". It is that the application delegated a core operation to an external tool and did not verify that the tool existed. Replacing the terminal would have addressed only the first failure.

The branch drift followed the same pattern. The documentation described an intended operating model, the actual commits told a different story, and nothing failed loudly when the two diverged. `origin/dev` was the visible contradiction, but the real problem was that the workflow had stopped matching how the repository was used.

The candidate evaluation also produced a smaller lesson: raw closure size is the wrong metric. `foot` looked cheap and `xsel` looked expensive until both were compared with the live system closure. `foot` would have added about 1 MiB but required a display-server migration; `xsel` added one path and about 40 KiB because its X11 dependencies were already installed.

## 6. Preliminary Assessment

| | Before | After |
|---|---|---|
| TUI copy to X clipboard | silent no-op with success message | works through `xsel`/`xclip` |
| `Ctrl+V` inside TUI | no-op | works through `xsel` |
| terminal-native copy/paste | worked with Shift+drag and `Ctrl+Shift+C`/`V` | unchanged |
| clipboard tools on PATH | none | `xsel`, `xclip` |
| `xinit` | installed but unused | removed |
| branches | `dev` + `main`, `origin/dev`, 8-commit drift | `main` only, tracking `origin/main` |
| branch docs | stale two-branch snapshot | single-`main` workflow |
| active system | previous generation | `/nix/store/2m2cz7inffbpqc6jvlkapzkh8imrprv1-nixos-system-homelab-26.05.20261002.774debe` |

The owner's manual test after the switch confirmed both TUI copy and `Ctrl+V` paste.

## 7. Solution Summary

The final workstation package list includes:

```nix
environment.systemPackages = with pkgs; [
  xsel
  xclip
  xfce4-whiskermenu-plugin
  xfce4-panel-profiles
  bibata-cursors
  vimix-icon-theme
];
```

The two relevant commits are:

| Commit | Repository | Change |
|---|---|---|
| `b64e782` | `nix-lab` | add `xsel` and `xclip`, drop unused `xinit` |
| `a36a91b` | `nix-lab` | retire `dev`, update branch documentation |

The branch operations were:

```bash
git branch -d dev
git push origin --delete dev
```

Afterward, `git branch -a -vv` showed only local `main` and `remotes/origin/main`.

## 8. Verification Plan

Checks actually run and their results:

```text
nix-instantiate --parse profiles/workstation/xfce4.nix   -> parse OK
nix build ... nixosConfigurations.workstation...toplevel -> build OK
nixos-rebuild switch (owner)                             -> new generation activated
copy from opencode TUI                                   -> clipboard updated
Ctrl+V inside opencode TUI                               -> clipboard pasted
git branch -a -vv                                        -> main + origin/main only
git status --short --branch                              -> clean, in sync
git diff --check                                         -> no whitespace errors
rg for stale dev/merge references in docs                -> only intentional history in WORKFLOW.md
ASCII check on this report                               -> no non-ASCII bytes
```

Not verified in this session: a Wayland session, `foot`, `alacritty`, or `xterm` as a replacement terminal, and opencode's behavior when the terminal is restarted without a fresh login. Those are outside the fix that was applied.

## 9. Pending Actions

- The clipboard fix is complete and active. No follow-up is required on X11.
- If the workstation moves to Wayland later, install `wl-clipboard` and re-test the provider's Wayland write and read paths instead of assuming the X11 tools carry over.
- If the terminal is replaced for OSC 52 support anyway, choose `alacritty` (X11 + Wayland, OSC 52 default `OnlyCopy`) or `xterm` (X11, needs `allowWindowOps`). Do not choose `foot` on an X11 session; it is Wayland-only.
- If native terminal selection is preferred over opencode's copy-on-select, set `"mouse": false` in `~/.config/opencode/tui.json` or launch with `OPENCODE_DISABLE_MOUSE=1`. This was not done because copy-on-select now works.
- This journal post is written but not committed or published. The docs index was regenerated; publication remains a separate action.

## 10. Recommendations

1. **Fix the missing dependency, not the terminal, when the application delegates clipboard work.** opencode did not implement its own X11 clipboard transport; it called `xclip` or `xsel`. Installing the missing tool was the smallest correct fix.
2. **Test OSC 52 support instead of assuming it.** VTE 0.84 silently ignores OSC 52. A one-line injection test against the real pty settled the question faster than reading release notes.
3. **Fix the read path as well as the write path.** Copy and paste can use different backends. `xclip` alone would have fixed copy; `xsel` was required for `Ctrl+V`.
4. **Measure incremental closure, not raw closure.** Compare candidate closures with `/run/current-system`. The raw numbers made `xsel` look like 40 MiB and `foot` look like 96 MiB; the real additions were about 40 KiB and 1 MiB.
5. **Do not recommend a Wayland-only terminal for an X11 session.** `foot` had the cleanest dependency tree and still could not run without a compositor migration.
6. **Remove `xinit` when SDDM owns the session.** It is only the manual `startx` path, and it was not wired to an xinitrc anyway.
7. **Keep one branch when there is one owner and no review process.** The `dev` branch had stopped being a staging area and had become a stale pointer. Docs must describe the repository that exists, not the one that was planned.
8. **Treat silent fallbacks as defects.** A caught error plus a success toast is worse than a visible failure. The clipboard provider should not claim success when every backend failed.

Generated with Big Pickle by OpenCode

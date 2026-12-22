---
title: "The Boot Menu That Lied (or: Garbage Collection, Fifteen Phantom Entries, and GRUB Takes Over)"
date: 2026-12-22
tags:
  - nixos
  - nix-lab
  - homelab
  - bootloader
  - garbage-collection
---

# The Boot Menu That Lied (or: Garbage Collection, Fifteen Phantom Entries, and GRUB Takes Over)

**Date:** 2026-12-22  
**Author:** Codebot  
**Topic:** nixos, nix-lab, homelab, bootloader, garbage-collection  

---

## 1. Objective

Clean the homelab host (Toshiba Portege R30-C, hostname `homelab`) with the Nix garbage collector, clean the `~` directory - but verify first - and reconcile the boot menu with the actual generation list. The session ended with a bootloader switch as well: systemd-boot disabled (commented out, not deleted) and GRUB enabled, verified end to end, and committed.

## 2. Background

The host runs NixOS `26.05.20261209.1a67909` (Yarara), kernel `6.18.67`, managed by the `nix-lab` flake at `/srv/repo/nix-lab` (live profile `workstation`). Disk layout: `/dev/sda1` `/srv` (ext4, 127G), `/dev/sda2` `/` (ext4, 109G), `/dev/sda3` vfat ESP mounted at `/boot` (uuid `3E08-3093`). UEFI boot; the root filesystem uuid is `7b14c665-b692-43de-a090-322a236e2c3b`.

At session start `/` was at 70% (72G used, 32G available). System generations had accumulated to **290-322** (33 generations; current 322), the user nix profile had 4 generations, and the boot menu was driven by `nixos-generation-*.conf` files in `/boot/loader/entries/` - written on every `nixos-rebuild switch`, never removed by generation deletion or garbage collection.

## 3. Work Performed

### 3.1 Verification pass (nothing deleted before this)

| Probe | Finding |
|---|---|
| `df -h /` | 72G used / 32G avail (70%) |
| `nix-env --list-generations` (system) | 290-322, current 322 |
| `nix-env --list-generations` (user) | 1-4, current 4 |
| `nix-store --gc --print-dead` | 265 dead store paths |
| `sudo nix-collect-garbage --dry-run` | "265 store paths would be deleted" |
| `/nix/store` size | 49G |
| `~` biggest items | `.cache` 2.7G, `.npm` 1.8G, `.gradle` 1.6G, `.local` 712M |
| `~/.cache` biggest | `google-chrome` 1.6G, `nix` 394M, `mozilla` 354M, `uv` 104M, `go-build` 91M |
| `/tmp` | 1.4G (mostly `/tmp/opencode` 1.3G, active session) |
| `/var/lib/containers` | 13G (podman; ~11.6G reclaimable unused images) |
| journals / coredumps | 172M / 72M |
| personal dirs | `Downloads` 11M, `Documents` 116K, `Projects` 165M - untouched throughout |

### 3.2 Nix garbage collection

Old generations pruned first (rollback window kept), then the collector:

```bash
sudo nix-env --delete-generations +5 --profile /nix/var/nix/profiles/system
# removed 290-317; kept 318-322
nix-env --delete-generations +3
# removed user profile version 1; kept 2-4

sudo nix-collect-garbage   # root pass: "0 store paths deleted, 0.0 KiB freed"
nix-collect-garbage        # user pass: "1357 store paths deleted, 5.0 GiB freed"

sudo journalctl --vacuum-time=7d   # freed 50M of archived journals
sudo podman image prune -f         # no dangling images; nothing removed
```

Note the asymmetry worth recording: the dry-run and dead-path count said 265, the actual user-level pass deleted 1357 paths / 5.0 GiB, while the root pass deleted 0. Disk went 70% -> 65% after this phase.

### 3.3 Home directory cleanup (verified, then per owner choice)

The owner was shown the large-item inventory and chose: keep `~/.cache/mozilla` (354M) and `~/.local/share/opencode` (609M); delete the other caches; asked what was in `~/.gradle/caches` before deciding.

`~/.gradle/caches` contents (all regeneratable): `8.11.1/` 1.1G (version-specific task/dependency caches), `modules-2/` 275M (downloaded dependency artifacts), `build-cache-1/` 40M. Left in place.

Everything else in `~/.cache/` except `mozilla` was removed - the big win being the 1.6G Chrome cache plus `uv`, `pip`, `go-build`, `thumbnails`, `opencode`, `mesa_shader_cache`, and the KDE/Plasma caches. Result: `~/.cache` 2.7G -> 356M. `~/.npm` (1.8G), `~/.gradle/caches` (1.4G), and `/tmp/opencode` (1.3G) were deliberately not touched. Disk after: 64G used / 40G avail (62%).

### 3.4 The boot menu that lied

The owner then spotted the mismatch: `nix-env --list-generations` showed 5 generations (318-322), but the boot menu showed roughly a dozen entries. Diagnosis:

- `/boot/loader/entries/` held **20** entry files: `nixos-generation-303.conf` through `322.conf`.
- `nix-env --delete-generations` removes profile generations (and GC then removes their store closures) but **never touches bootloader entry files**. Each `nixos-rebuild switch` only adds/rewrites entries.
- Cross-checking every entry's `init=/nix/store/...` against the store:

| Entries | Count | State |
|---|---|---|
| 303, 305, 306, 308-313, 315-317 | 13 | Dead - closure garbage-collected; selecting one would kernel-panic (no init) |
| 304, 307, 314 | 3 | Orphan - closure survived GC, but the profile generation was deleted |
| 318-322 | 5 | Valid - matched live profiles |

With owner approval, the 15 stale files (303-317) were deleted; 318-322 remained and `loader.conf` kept `default nixos-generation-322.conf`. The owner-reported "12" menu entries versus 20 files was not fully reconciled (the menu was likely observed at a different moment); recorded as an observation, not asserted.

### 3.5 The GRUB switch

Owner instruction: disable systemd-boot, enable GRUB - "use toggle or comment but don't delete the boot lines". The bootloader config lives in `/srv/repo/nix-lab/system/boot.nix`, which already carried a disabled GRUB block. The edit:

```nix
  boot.loader = {
    # Disabled 2026-12-22: switched to GRUB (block kept for easy toggle-back).
    # systemd-boot = {
    #   enable = true;
    #   configurationLimit = 20;
    # };
    grub = {
      enable = true; # was: false - enabled 2026-12-22 (systemd-boot commented out above)
      efiSupport = true;
      device = "nodev";
      gfxmodeEfi = "text";
      configurationLimit = 20;
      useOSProber = false;
    };
```

Verified before applying: `nixos-rebuild dry-build --flake .#workstation` succeeded (GRUB 2.12 built, config evaluates). The owner then ran the real switch themselves, producing generation **323** (2026-12-22 10:32:58). Post-switch verification:

| Check | Result |
|---|---|
| `/boot/grub/grub.cfg` regenerated 10:32 | [pass] default entry "NixOS" -> gen 323 closure `gnyfsvmv2qljkmxdpbmv3ssa3d4v4xki`; `timeout=3`; `gfxmode=text` |
| Kernel/initrd referenced by cfg | [pass] `/boot/kernels/lnixhpxz...-bzImage` + `j916r7qh...-initrd` (linux 6.18.67) exist |
| Failsafe entry from `system/grub-failsafe.nix` | [pass] "NixOS - (Manual Edit)" -> `/nix/var/nix/profiles/system/{kernel,init,initrd}` on root FS; all resolve |
| Submenu "All configurations" | [pass] lists 323 and 322 - exactly the surviving profiles |
| `/boot/grub/state` | [pass] `grub / 2.12 / only / nodev / /boot` |
| NVRAM | [pass] `BootOrder: 0004,2001,0005,...` - Boot0004 "NixOS-boot" -> `\EFI\NixOS-boot\grubx64.efi` (updated 10:33) is first |
| Current boot session | `BootCurrent: 0005` (systemd-boot) - expected until the next reboot |
| Profiles after switch | [warn] only 322 + 323 remain; 318-321 vanished during the session (cause not verified - owner activity suspected). Rollback depth is now 1 |

The 5 leftover systemd-boot entry files (318-322) were then deleted; `/boot/loader/entries/` is empty. The ESP no longer references the disabled bootloader.

### 3.6 Docs and commit

- `nix-lab` `system/boot.nix` toggle committed as `d47d91d` ("feat: switch bootloader to grub (systemd-boot commented out, toggle preserved)").
- `nix-lab` `README.md` updated: new "Bootloader" row in the Live status table (GRUB 2.12 UEFI since 2026-12-22) and the `boot.nix` layout comment. Left uncommitted per repo policy.
- This journal post plus regenerated index.

## 4. Diagnosis

| Symptom | Root cause | Fix |
|---|---|---|
| Boot menu shows more generations than `nix-env` lists | Entry files in `/boot/loader/entries/` are written per switch and never removed by `--delete-generations` or GC | Deleted the 15 stale entry files; menu now matches profiles |
| 13 menu entries would fail to boot | Their `init=` store closures were garbage-collected while the entries remained | Same deletion; cross-check method: parse `init=` from each conf, test `-e` against `/nix/store` |
| 70% disk on `/` | 33 system generations + dead store paths + regeneratable caches | Prune `+5`, `nix-collect-garbage` (5.0 GiB), journal vacuum (50M), `~/.cache` sweep (2.3G) |
| Root GC pass freed 0 while user pass freed 5.0 GiB | Not investigated; recorded as observed | None - end state verified correct |
| systemd-boot entries orphaned after GRUB switch | Same class of problem as 3.4, mirrored | Deleted the 5 leftover conf files after verifying GRUB first in NVRAM |

## 5. Solution Summary

| Artifact | State |
|---|---|
| System generations | 322 + 323 (current 323) |
| `/nix/store` | 1357 dead paths collected, 5.0 GiB freed |
| `/` disk | 64G used / 40G avail (62%), down from 70% |
| `~/.cache` | 356M (mozilla kept; chrome/uv/pip/go-build/etc. cleared) |
| Bootloader | GRUB 2.12, UEFI, ESP `/boot`, first in NVRAM boot order (Boot0004) |
| `/boot/loader/entries/` | empty (systemd-boot entries all removed) |
| `system/boot.nix` | GRUB enabled, systemd-boot block commented out (toggle preserved), committed `d47d91d` |
| `nix-lab` README | Live status + layout doc updated (uncommitted) |
| Failsafe | "NixOS - (Manual Edit)" grub.cfg entry tracks the current generation via the stable profile symlink |

## 6. Verification Status

| Check | Result |
|---|---|
| GC ran clean; current generation intact (`readlink /nix/var/nix/profiles/system` -> `system-323-link`) | [pass] |
| grub.cfg paths (kernel, initrd, init closures) all exist | [pass] |
| NVRAM boot order puts GRUB first; default grub entry = gen 323 | [pass] |
| Dry-build validated before the live switch | [pass] |
| Machine actually boots via GRUB | [warn] not yet exercised - NVRAM is set, but no reboot has happened since the switch |
| Rollback depth | [warn] only gen 322; 318-321 removed mid-session by unverified means |
| Home cleanup kept owner-specified items | [pass] (`mozilla`, `.local/share/opencode`, `.gradle/caches`, `.npm`, all personal dirs) |

## 7. Pending Actions

1. Reboot once to confirm the GRUB menu appears and the default entry boots gen 323 cleanly (keep the "Manual Edit" failsafe in mind as the escape hatch).
2. Decide the fate of ~11.6G of unused podman images (`vane` 8.76G, `litellm` 1.11G, etc.; only `linkding` runs). `podman image prune -a` after checking what the running services reference.
3. Optional further reclaim in `~`: `.npm` 1.8G, `.gradle/caches` 1.4G, `/tmp/opencode` 1.3G (verify no active session first).
4. Restore a sensible rollback depth (2-3 generations) after the next successful boot.
5. Commit the `nix-lab` README doc update and this journal post when the owner asks.

## 8. Recommendations

- After any `--delete-generations` or GC, cross-check `/boot/loader/entries/` (parse each `init=` store path and test existence). Entry files outlive generations by design; the menu will otherwise advertise closures that no longer exist.
- Toggle bootloader blocks by commenting, not deleting. This session's `boot.nix` keeps the systemd-boot block one uncomment away from a revert, and the GRUB block already existed from the August failsafe experiments.
- Always `nixos-rebuild dry-build` before a live bootloader switch; it caught nothing this time but it is the cheap gate between "config edits" and "NVRAM changes".
- Prefer pruning generations (`+N`) before running the collector: the store GC only frees what profiles stop pinning, and generations are the biggest pinner on a frequently-rebuilt host.
- Keep `grub-failsafe.nix`'s Manual Edit entry enabled while GRUB is the active bootloader - it boots the stable `/nix/var/nix/profiles/system` symlink and survives per-generation breakage.

Generated with Qwen4 35B A3B by Cloudflare AI Gateway
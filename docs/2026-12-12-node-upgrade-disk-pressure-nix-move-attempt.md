---
title: "Node 22 upgrade, disk pressure, and a failed /nix bind move (reverted)"
date: 2026-12-12
tags:
  - nixos
  - homelab
  - nodejs
  - disk
  - nix-store
  - troubleshooting
---

# Node 22 upgrade, disk pressure, and a failed /nix bind move (reverted)

## 1. Objective

- Capture the full session starting from a host profile diff snapshot, through a NixOS `nixos-26.05` flake update intended to bring `nodejs_22` forward, dealing with build/disk failures, a failed attempt to move `/nix` to `/srv/nix` via bind mount (reverted), cleanup, and an open plan to resize partitions for a dedicated future `/nix` partition.

## 2. Background / starting point (diff snapshot context)

From `~/Documents/homelab-host-profile.md` (snapshot 2026-12-03 baseline, appended 2026-12-11 diff):

- Host `homelab` (Portege R30-C), NixOS 26.05 “Yarara”, kernel 6.18.54 at the time of those notes.
- Flake `nix-lab` (`/srv/repo/nix-lab`, GitHub `thsigit/nix-config`, branch `main`).
- Nixpkgs pinned to `nixos-26.05` rev `774debe…` (2026-10-02) in the system/lock context recorded earlier; upstream `nixos-26.05` HEAD seen as `1a67909…` (2026-12-09).
- OpenCode toolchain captured then: OpenCode `1.19.5+810c0eb`, Node `v22.23.3`, npm `10.9.9` (flake pin `opencode` `v1.19.5`, locked `810c0eb…`).
- Disk/layout (relevant): `/` on `/dev/sda2` ext4 ~69G (was ~78–99% at various points), `/srv` on `/dev/sda1` ext4 ~167.6G (~36% used), `/boot` on `sda3` vfat. `/nix/store` lived on the same filesystem as `/` (sda2 overlay in practice for store paths on root).

This session appended software-status notes (NixOS current rev, upstream comparison, OpenCode toolchain) to the host profile.

## 3. Goal: update Node.js to latest in the 22.x line (NixOS 26.05)

- Question raised: can we get a newer `nodejs_22` than `v22.23.3`? Checked with `nix eval --raw nixpkgs#nodejs_22.version` in `nix-lab`: **22.23.3** on the old pinned nixpkgs.
- Clarification: updating Node “to latest v22” means updating the `nixpkgs` input (channel `nixos-26.05`) so the locked rev provides a newer `nodejs_22` if backported; changing only the package attr is not the usual path. `nix flake update` alone updates inputs per flake rules; `nix flake update nixpkgs` updates only nixpkgs (partial/surgical). Expectation noted that upstream had newer v22 in some contexts, but availability depends on the `nixos-26.05` snapshot.

## 4. Flake update and rebuild attempts (what happened)

### 4.1 Updated flake
- Ran `nix flake update nixpkgs` in `/srv/repo/nix-lab` (moved nixpkgs to `nixos-26.05` HEAD at the time: `1a67909…`, 2026-12-09). `flake.lock` changed.

### 4.2 Build failures encountered (in order)
1. **`python3.13-pillow-jpls` test failures** causing `copyparty` build to fail (cascade into `system-path`, service units). Root cause traced to upstream package/test issues in the updated nixpkgs snapshot (not the Node change).
   - Decision: temporarily **remove Copyparty** from config to unblock.
   - Changes (committed in `nix-lab`): removed `./copyparty.nix` import from `common/storage/default.nix`, removed `copyparty` from `environment.systemPackages` in `common/packages/default.nix` (commit message e.g. “remove copyparty”).

2. **Disk space on `/` (`/dev/sda2`)**
   - Repeatedly near full (e.g. ~97–99%). Ran `nix-collect-garbage -d`, vacuumed journals, etc., freed some space temporarily, but builds continued to fail due to lack of space at different stages.

3. **`google-chrome` build failure**: `No space left on device` while extracting/copying large files (e.g. `resources.pak`, `v8_context_snapshot.bin`, missing dirs) for `google-chrome-... .drv`.
   - Decision: temporarily **remove `google-chrome`** from `profiles/workstation/packages.nix` (commit “tmp: remove google-chrome from workstation”) to unblock.

4. **`open-webui` frontend build failure**: `ENOSPC: no space left on device` during Vite/SvelteKit build (copying Pyodide assets), causing `open-webui-frontend` / `open-webui` / units to fail.
   - Decision: temporarily **remove Open WebUI** from `ai-common/default.nix` imports and remove `open-webui` from `nixpkgs.config.allowUnfreePredicate` in `flake.nix` (commit “tmp: remove open-webui from ai-common stack”).

### 4.3 Result after workarounds
- With those temporary removals and cleanup, rebuild/switch succeeded in that session context.
- Verification:
  - `node --version` → **v22.23.5**
  - `npm --version` → **10.9.9**
  - `nix eval --raw nixpkgs#nodejs_22.version` in `nix-lab` → **22.23.5**

So the nixpkgs update brought `nodejs_22` to **22.23.5** in that snapshot (goal achieved for “latest in nixos-26.05 at that time”), while several packages/services were temporarily removed and `flake.lock` remained modified/uncommitted work-in-progress notes from the session.

## 5. Disk pressure findings

- `/dev/sda2` (`/`, contains `/nix/store`) was consistently tight; after cleanup became ~89% free in one check but remained a constraint during large builds/fetches.
- Notable large consumers seen in `/nix/store` examples: multiple `go` versions (hundreds of MB total across versions), `chromium-unwrapped` ~675M, large Chrome builds, `tmuxai`/`apache-answer` modest, workstation apps small.
- Discussion: removing packages/services helps future closures but GC is needed to reclaim store space; moving `/nix` off sda2 was considered.

## 6. Attempted move: bind-mount `/nix` to `/srv/nix` (reverted)

### 6.1 Plan (no failsafe profile)
- Copy whole `/nix` to `/srv/nix` on sda1 (`/srv` had free space), add `system/nix-bind.nix` binding `/nix` -> `/srv/nix` (`neededForBoot = true`) imported from `system/default.nix`, rebuild/switch, verify, then later clean old hidden `/nix` on sda2 offline (rescue USB).

### 6.2 Actions taken
- Created `/srv/nix`, ran `rsync -aHAXx /nix/ /srv/nix/` (completed; sizes/entry counts matched in checks: both ~40G, 39926 store entries observed).
- Added `system/nix-bind.nix`, imported in `system/default.nix`, committed (`bind /nix to /srv/nix to free root space`, later reverted).
- Switched to new generation with bind.

### 6.3 Outcome
- **Latest generation (with bind) failed to boot.** System booted to a previous generation instead.
- Reverted the bind change in `nix-lab` (`git revert ...`, commit `Revert "bind /nix to /srv/nix to free root space"`) and cleaned up `/srv/nix` (`rm -rf /srv/nix`) after returning to the working generation/config path.
- Verification of the bind mount from the live broken-context tooling was unreliable in-session; the practical result was: do not proceed with this bind approach without fixing boot/mount ordering and proper testing.

## 7. Current state notes (end of session)

- Node upgraded in practice on the running system to **v22.23.5** (via the successful rebuild after temporary removals) and `nixpkgs#nodejs_22.version` reports **22.23.5** in the updated lock context used.
- Temporary removals committed in `nix-lab` (to be revisited): Copyparty removed, Google Chrome removed from workstation packages, Open WebUI removed from ai-common stack and unfree allowlist entry adjusted accordingly.
- `/nix` remains on `/dev/sda2` (root). `/srv/nix` was removed. `/srv` is on sda1 with free space (~101G free at earlier checks) but resizing/repartitioning to give a dedicated `/nix` partition was deferred.

## 8. Open issue / plan to revisit later (partitioning)

Disk layout observed (GPT, `/dev/sda`):
- `sda1` ~167.6G ext4, label `srv`, mounted `/srv` (used ~56G, free ~101G earlier)
- `sda2` ~69.8G ext4, label `root`, mounted `/` (and `/nix/store` in practice)
- `sda3` ~1G vfat, `/boot`

Considered options:
- Bind mount `/nix` to `/srv/nix` — attempted, caused boot failure, reverted (needs safer ordering/testing).
- Resize/shrink `sda1` and create a new dedicated partition for `/nix` (offline, rescue USB recommended). Partition table has sda1 followed immediately by sda2 (no usable gap), so shrinking sda1 filesystem+partition and creating a new partition in the freed space is the path (less risky than moving sda2). Growing into space after sda2 is not possible because sda3 follows.

Discussion points:
- Squeezing `sda1` down too much leaves `/srv` tight (risky). Aiming for roughly **sda1 ~85G, new `/nix` ~75G** (or similar median choices) was discussed; final sizing deferred.
- Any partition resize must be done offline (live USB), with backups, shrinking ext4 then partition, then creating/formating new ext4 for `/nix` and configuring NixOS mounts carefully.

## 9. Recommended follow-ups (when revisiting)

1. Decide target sizes (e.g. `/srv` kept comfortably vs `/nix` ≥80–100G if possible). Do not shrink sda1 so much that `/srv` becomes unsafe.
2. Use a NixOS/rescue USB: backup critical data, shrink `sda1` (filesystem then partition), create new partition (label e.g. `nix`), format ext4.
3. Move/copy `/nix` to the new partition carefully (offline or controlled), then configure NixOS `fileSystems` for `/nix` (and ensure correct mount ordering relative to others). Test boot via generations/rescue plan.
4. Revisit temporary removals: re-add Copyparty/Open WebUI/Google Chrome only after space and upstream fixes are acceptable; prefer adding back gradually and validating builds.
5. Keep `nixpkgs` on `nixos-26.05` and review `flake.lock` diffs carefully before applying major updates; consider periodic GC and generation pruning to manage `/` (or the new `/nix`) space.

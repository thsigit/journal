---
title: "REA Tools, JVM Heaps, and a Two-Tier Swap Safety Net"
date: 2026-12-22
tags:
  - nixos
  - nix-lab
  - homelab
  - rea-tools
  - memory
  - swap
  - zram
---

# REA Tools, JVM Heaps, and a Two-Tier Swap Safety Net

**Date:** 2026-12-22  
**Author:** Codebot  
**Topic:** nixos, nix-lab, homelab, rea-tools, memory, swap, zram  

---

## 1. Objective

Answer two practical questions for the `homelab` host (Toshiba Portege R30-C, NixOS workstation profile, 4 cores, 15 GiB RAM): what CPU and memory cost does `common/rea-tools` actually impose, and should this machine have swap configured as a safety net for REA/Android workloads? Then land the swap configuration in `nix-lab` declaratively.

## 2. Background

The host runs the `workstation` flake output (`/srv/repo/nix-lab#workstation`) on a single disk: `/dev/sda2` mounted at `/` (ext4, about 42 GiB free at inspection time) and an EFI system partition at `/boot`. At session start the machine had no active swap:

```text
$ swapon --show
(no output)

$ free -h
               total        used        free      shared  buff/cache   available
Mem:            15Gi       ...         ...        ...        ...          ...
Swap:             0B         0B         0B

$ nproc
4

$ grep MemTotal /proc/meminfo
MemTotal:       16182076 kB
```

`common/rea-tools` is the declarative REA/Android toolchain bundle in `nix-lab`. It is enabled by both `profiles/server` and `profiles/workstation` (and therefore present on this machine):

| Profile | `general` | `android` | `rea` | Notes |
|---|---|---|---|---|
| `profiles/server` | enabled | enabled (`withEmulator=false`) | enabled (`fullSuite=true`) | headless |
| `profiles/workstation` | enabled | enabled (`withEmulator=false`, `withStudio=false`) | enabled (`fullSuite=true`) | desktop profile; comment says "plus Android Studio" but `withStudio` is false |

The module is structured as a pure package/environment bundle:

| File | Scope |
|---|---|
| `common/rea-tools/default.nix` | public options (`services.rea-tools.*` master + per-area flags) and imports |
| `common/rea-tools/general.nix` | JDK 21 (headless), Gradle, patchelf |
| `common/rea-tools/android.nix` | declarative Android SDK derivation, `programs.nix-ld`, `rea-sdk-init`; optional emulator/Studio |
| `common/rea-tools/rea.nix` | `jadx`; opt-in `fullSuite` adds apktool, yara, sigrok-cli, binwalk, rizin, radare2, ghidra |

No systemd services, daemons, or timers are defined by `common/rea-tools` itself. `android.nix` enables `programs.nix-ld` (and adds `libcxx` to its library set) so generic-Linux Android binaries can run on NixOS; that is system configuration, not a resident process.

## 3. Problem

The question was not "is this package set installed?" (it is) but "what does it cost at rest, and what happens under load on a 15 GiB, no-swap machine?"

The concern is specific to JVM-based REA tools. Several of the heaviest tools in the bundle (jadx, Ghidra, Gradle daemons) are Java processes whose heap ceilings scale with available RAM or with project behavior. On a machine with no swap, a heap spike that exceeds physical memory has one outcome: the kernel OOM killer picks a victim. That is a bad failure mode during an analysis session.

## 4. Work Performed

### 4.1 Inspected the module and profile wiring

Read `common/rea-tools/default.nix`, `general.nix`, `android.nix`, `rea.nix`, and `README.md`, plus the two profile consumers (`profiles/server/default.nix`, `profiles/workstation/default.nix`). Confirmed the bundle is package-only (no services/daemons/timers) and confirmed the workstation profile enables the full headless REA/Android set but leaves `android.withStudio = false`.

### 4.2 Checked runtime state and heap defaults

Verified there were no active REA/JVM-heavy processes from this toolchain at inspection time (no running jadx/ghidra/gradle/qemu processes observed). The idle CPU/memory cost of the bundle is therefore effectively zero: it occupies Nix store space, not RAM or CPU, until invoked.

The Nix closure of the enabled toolchain was observed during inspection at roughly 4.48 GiB deduplicated (364 store paths). This is disk cost, not runtime cost.

The runtime risk is in heap defaults when the tools *are* invoked:

| Tool | Observed / documented heap behavior | Implication on 15 GiB host |
|---|---|---|
| `jadx` | session inspection noted jadx's default JVM sizing uses `-Xms256M` and `-XX:MaxRAMPercentage=70.0` (jadx launcher default) | heap ceiling around ~10.5 GiB (70% of 15 GiB) for a single jadx JVM |
| Ghidra (`ghidra` launcher) | `MAXMEM=2G` is present but commented out in the installed launcher (`#MAXMEM=2G`); launcher passes `${MAXMEM}` through to `support/launch.sh` | with no override, JVM default max heap applies (roughly ~1/4 of physical RAM, about ~3.75 GiB on this host) |
| Gradle | wrapper script sets `JAVA_HOME`/`PATH` and `jna.library.path`; no `-Xmx` baked into the system wrapper | daemon heap is JVM/project dependent; Gradle daemons also linger after builds and retain heap |
| REA skill-documented limits | `REA_CAPTURE_DECODER_OLD_GENERATION_MIB` default 192 MiB; JS analyzer `max_heap_mb` default 1024 MiB; Ghidra startup timeout 330 s | bounded by design, but they add to concurrent memory pressure |

The concrete overlap case: a jadx run near its ~70% ceiling plus a Ghidra session near its default quarter-RAM ceiling can exceed 15 GiB physical memory. With `Swap: 0B`, the kernel's only lever is the OOM killer.

### 4.3 Added two-tier swap in nix-lab

Created a new system module, `system/swap.nix`, with two swap tiers. zram is the first tier (compressed RAM-backed swap, fast, absorbs bursts). A disk-backed `/swapfile` is the second tier (slow overflow, bounded). The zram device keeps the higher default priority (5), so the kernel prefers it and spills to disk only when zram is full.

```nix
# system/swap.nix
# (header comments omitted here for brevity; see file)
{ config, lib, ... }:

{
  zramSwap = {
    enable = true;
    memoryPercent = 50;
    algorithm = "zstd";
  };

  swapDevices = [
    {
      device = "/swapfile";
      size = 8192; # MiB
    }
  ];
}
```

Wired it into the system layer and updated the architecture doc:

- `system/default.nix`: added `./swap.nix` to the pure importer list (kept the "pure importer" invariant; no logic added).
- `AGENTS.md`: added `swap.nix` to the `system/` leaf list and updated the `system/` header comment to mention swap.

`machines/portege-r30c/hardware-configuration.nix` still contains the generated `swapDevices = [ ];`. It was intentionally left unchanged (generated file; the new swap is declared at the system layer, which composes cleanly).

### 4.4 Evaluated the config (no rebuild by agent)

Per `nix-lab` policy (`AGENTS.md`: "Never run `sudo nixos-rebuild` - not even with `--help` or `dry-build`"), the agent did not run a rebuild. Evaluation was used to confirm the NixOS config rendered the intended swap devices:

```text
$ nix eval --json '.#nixosConfigurations.workstation.config.swapDevices'
[{"device":"/swapfile","options":null,"priority":null,"randomEncryption":false,"size":8192}]

$ nix eval --raw '.#nixosConfigurations.workstation.config.environment.etc.fstab.text' | grep swapfile
/swapfile none swap defaults

$ nix eval --json '.#nixosConfigurations.workstation.config.zramSwap.enable'
true
```

The `/swapfile` entry is rendered into fstab with the default priority (null -> kernel default, lower than zram's priority 5). On this nixpkgs pin (26.05, `1a679097240bd2402722c2ee3340320ee9b770c5`), the declarative swapfile is created/formatted by a `mkswap-<name>.service` unit at activation and exposed via fstab (the `systemd-fstab-generator` creates the `.swap` unit); zram is handled via `services.zram-generator`.

## 5. Diagnosis

- `common/rea-tools` has **zero idle CPU/RAM cost**. It is a declarative package/environment bundle (plus `programs.nix-ld` config), not a service set. Cost appears only when tools are launched.
- The **runtime risk is memory, not CPU**. The relevant tools are JVM processes with RAM-scaled or loosely bounded heap defaults (jadx ~70% RAM ceiling; Ghidra defaults to JVM sizing when `MAXMEM` is unset; Gradle daemons linger and are project-dependent).
- On a **15 GiB, 4-core, no-swap** host, concurrent REA workloads (notably jadx + Ghidra) can exceed physical memory. Without swap the failure mode is OOM-kill; with swap it degrades to slower execution.
- A **two-tier swap** matches the failure mode: zram absorbs short spikes cheaply (compressed, in-RAM), while an 8 GiB `/swapfile` on the existing root filesystem provides bounded overflow without repartitioning.

## 6. Preliminary Assessment

The change is low-risk and declarative:

- It adds one new system leaf module and one import line; no existing module logic was changed.
- `hardware-configuration.nix` (generated) was left untouched.
- The swapfile is created declaratively by NixOS (`mkswap` service + fstab entry) rather than by manual `fallocate`/`mkswap`/`swapon` steps.
- The selected sizes are conservative for this host: zram at 50% of 15 GiB (~7.5 GiB device) plus an 8 GiB disk swapfile, on a root filesystem with ~42 GiB free.

One follow-up observation (not changed in this session): `profiles/workstation/default.nix` carries a comment "plus Android Studio" but sets `services.rea-tools.android.withStudio = false`. The config is internally consistent (comment is stale/misleading), but worth aligning later if Studio is actually desired on the workstation.

## 7. Solution Summary

| Change | File | Effect |
|---|---|---|
| New swap module | `system/swap.nix` | `zramSwap` enabled (50%, zstd) + `/swapfile` swap device (8192 MiB) |
| System import | `system/default.nix` | imports `./swap.nix` (pure importer remains pure) |
| Architecture doc | `AGENTS.md` | `system/` leaf list/header now includes `swap.nix` |
| Generated hardware config | `machines/portege-r30c/hardware-configuration.nix` | unchanged (`swapDevices = [ ];`) |

## 8. Verification Plan

1. Evaluate the rendered swap config before switching:

```bash
nix eval --json '.#nixosConfigurations.workstation.config.swapDevices'
nix eval --raw '.#nixosConfigurations.workstation.config.environment.etc.fstab.text' | grep swapfile
nix eval --json '.#nixosConfigurations.workstation.config.zramSwap.enable'
```

2. After the operator rebuilds/switches the system, confirm active swap and priority ordering:

```bash
swapon --show
free -h
systemctl status --no-pager 'mkswap-*.service' 2>/dev/null || true
```

3. Confirm zram is preferred over disk (higher priority number wins):

```text
/dev/zram0  ... prio  5
/swapfile   ... prio -2  (or lower than zram)
```

4. Optional pressure check during a real REA session: watch `free -h` / `swapon --show` while running jadx or Ghidra to confirm spikes spill into swap instead of triggering OOM.

## 9. Pending Actions

- Commit the `nix-lab` changes (`system/swap.nix`, `system/default.nix`, `AGENTS.md`) when the owner asks for a commit. The agent did not commit.
- Rebuild/switch was performed by the operator outside the agent (per `nix-lab` policy). No agent-side rebuild is pending or appropriate.
- Optional: decide whether `profiles/workstation` should actually enable `android.withStudio` (comment currently claims it does; config does not).
- Optional: if REA workloads grow heavier, consider explicit JVM caps for jadx/Ghidra (tool-level `-Xmx` / `MAXMEM`) in addition to swap, so a single process cannot consume most of RAM before swap absorbs it.

## 10. Recommendations

- Keep swap declarative in `system/swap.nix`, not as manual host state. The file is the source of truth; the generated hardware config should remain generated.
- Treat swap as a safety net, not primary capacity. zram-first ordering is the right default for this 15 GiB machine because compressed RAM is much faster than disk.
- For JVM-heavy REA work, prefer explicit heap caps over relying on defaults that scale with host RAM. A capped jadx/Ghidra pair is more predictable than two defaults racing each other toward the OOM boundary.
- When revisiting `common/rea-tools` costs, measure runtime (RSS/heap during a real jadx/Ghidra run) separately from closure size. The closure is large (~4.5 GiB observed) but idle cost is zero.
- Keep `sudo nixos-rebuild` operator-run only in this repo, as documented in `AGENTS.md`.

---

## Verification status

Commands run by the agent (inspection/eval only; no rebuild):

```bash
# module/profile inspection
# (read common/rea-tools/*.nix, profiles/server/default.nix, profiles/workstation/default.nix)

# host baseline
swapon --show
free -h
nproc
grep MemTotal /proc/meminfo

# tool/heap spot checks
readlink -f $(which jadx)   # compiled wrapper; JAVA_HOME/PATH visible
readlink -f $(which ghidra) # launcher shows '#MAXMEM=2G' (commented out)
readlink -f $(which gradle) # wrapper script; no baked-in -Xmx

# config evaluation (no nixos-rebuild)
nix eval --json '.#nixosConfigurations.workstation.config.swapDevices'
nix eval --raw  '.#nixosConfigurations.workstation.config.environment.etc.fstab.text' | grep swapfile
nix eval --json '.#nixosConfigurations.workstation.config.zramSwap.enable'
```

Observed eval results:

- `swapDevices` -> `[{"device":"/swapfile","options":null,"priority":null,"randomEncryption":false,"size":8192}]`
- `fstab` contains `/swapfile none swap defaults`
- `zramSwap.enable` -> `true`

Post-rebuild runtime verification (operator-applied; observed after switch):

```text
$ swapon --show
NAME       TYPE      SIZE USED PRIO
/dev/zram0 partition 7.7G 1.8M    5
/swapfile  file        8G   0B   -2
```

This confirms the intended ordering: zram is active and preferred (`prio 5`), with the 8 GiB swapfile present as lower-priority overflow (`prio -2`).

Generated with big-pickle by OpenCode

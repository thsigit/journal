# Chrome Heat on Portege R30-C: a Pinned Governor and a Software-Rendered Tab

**Date:** 2026-12-09  
**Author:** Codebot  
**Topic:** nixos, thermals, cpu-governor, intel-pstate, chrome, thermald, portege-r30c

---

## 1. Objective

Diagnose why Google Chrome was driving the Portege R30-C (Intel i5-6200U, Skylake, `nixos-homelab`) hot during normal use, capture a short time-series baseline, apply an immediate mitigation, and make the fix persistent in `nix-lab`.

## 2. Background

The host is a Toshiba Portege R30-C (`machines/portege-r30c`) running the `workstation` NixOS profile from `/srv/repo/nix-lab` (flake `.#workstation`, generation 286 / `nixos-system-homelab-26.05.20261002.774debe`). Chrome 154.0.8037.92 was running (13 processes) under X11 on a 4-thread i5-6200U (2 cores / 4 threads, 400–2300 MHz, `intel_pstate`).

Available thermal/telemetry on the host: `sensors` (coretemp `Package id 0` / `Core 0` / `Core 1`, `toshiba_acpi` fan, `pch_skylake`, `iwlwifi_1`, `acpitz`), `/sys/class/thermal/thermal_zone*`, `/proc/cpuinfo` MHz, and `ps` for per-process CPU.

## 3. Problem

Chrome use caused heat buildup over time. The question was not "is Chrome using CPU?" in the abstract, but which combination of power policy and Chrome workload was turning a modest load into sustained package heat on a small dual-core laptop.

## 4. Work Performed

### 4.1 Baseline snapshot

Initial state (before any change):

```text
CPU:    Intel i5-6200U, 4 threads, governor=performance, EPP=performance, 2300 MHz (all cores)
Load:   1.31 1.00 0.80
Chrome: 13 processes total; renderer PID 33395 ~27.6% CPU, network utility ~3.1%, GPU process 0.0%
Mem:    15 Gi total, 4.4 Gi used, no swap
Fan:    3720 RPM (toshiba_acpi)
Temps:  Package id 0 +59.0°C, Core 0 +57.0°C, Core 1 +57.0°C, pch_skylake +55.0°C
```

The hot renderer command line identified it as a normal tab renderer (`--type=renderer ... --renderer-client-id=6`, no extension). The GPU process was idle (0.0% CPU) and no VA-API userspace probe (`vainfo`) was installed, but the DRI render node was present (`/dev/dri/renderD128`). `thermald` was inactive; `tlp` was installed but inactive (`Power profile = unknown`).

### 4.2 100-second time-series monitor

A small logger was written to `/tmp/opencode/chrome-mon/monitor.sh` (samples every 2 s, writes TSV to `/tmp/opencode/chrome-mon/log.tsv`) capturing load, package/core temps, fan RPM, aggregate Chrome CPU, the top Chrome PID/CPU, average CPU MHz, and governor.

Summary over 43 samples (~100 s):

```text
samples=43
avg_pkg=58.0°C  max_pkg=62°C
avg_core0=55.8°C  avg_core1=56.3°C
avg_fan=3239 RPM  max_fan=3750 RPM (fan briefly read 0/30 during a tachometer dip while temp rose to 60-62°C)
avg_chrome_cpu=30.8%  max_chrome_cpu=30.9%
avg_mhz=2300  max_mhz=2301
governor=performance (constant)
```

Key observations from the trace:

- CPU frequency never dropped below ~2300 MHz; the `performance` governor held every core at max clock for the entire sample.
- Chrome load was steady, dominated by one renderer (PID 33395, ~27.6-27.7% CPU). The GPU process stayed at 0%, consistent with software rendering/decoding for that tab.
- Package temperature sat at 57-59°C and spiked to 62°C during a fan readout dip (0 RPM reported) before settling back as the fan returned to ~3720-3750 RPM.

### 4.3 Diagnosis

Three contributing factors, in order of impact:

1. **`performance` governor pinned at max clock.** `powerManagement.cpuFreqGovernor = "performance"` (from `system/power.nix`, paired historically with TLP per comment, but TLP was inactive). With `intel_pstate` and `energy_performance_preference=performance`, all cores ran at 2.3 GHz continuously, so even a single busy renderer converted directly into sustained heat instead of letting the CPU idle down between frames/timers.
2. **A software-rendered Chrome tab.** One renderer consumed ~28% CPU continuously while the GPU process used ~0% CPU. This is the "gets hot after a while" workload: a busy/animated/media-heavy page keeping a render thread hot on the CPU. The DRI render node exists (`/dev/dri/renderD128`), so the hardware path is available; the observed tab was not using it.
3. **No active proactive thermal manager.** `thermald` was inactive/not running, so there was no user-space thermal daemon to pre-emptively bias cooling/turbo on this Skylake laptop.

### 4.4 Runtime mitigation (applied immediately)

With passwordless sudo confirmed (`NOPASSWD`), the governor and EPP were switched at runtime on all `policy*` cores:

```bash
# applied (runtime, reversible, takes effect immediately)
for p in /sys/devices/system/cpu/cpufreq/policy*; do
  echo powersave > "$p/scaling_governor"
  echo balance_power > "$p/energy_performance_preference"
done
```

Verification after applying:

```text
policy0-3: gov=powersave epp=balance_power
cpu MHz:   ~1500-1600 MHz (down from pinned 2300 MHz)
```

### 4.5 Persistent fix in nix-lab

`/srv/repo/nix-lab` (branch `main`, clean before the change) was edited. The active host/profile context was confirmed: hostname `homelab`, live system/profile tracked as `.#workstation` for this machine (per operator), flake defines `portege-r30c` for system/server/workstation/failsafe/ai-gateway profiles. The change is in the shared `system/power.nix` imported by `system/default.nix`, so it applies to all Portege profiles.

`system/power.nix` diff (committed as `f0c8240`):

```nix
  # `powersave` lets the CPU idle down to ~400 MHz and burst to max on demand.
  # (`performance` pinned every core at max clock, running hot for no benefit.)
  powerManagement.cpuFreqGovernor = "powersave";

  # Proactively manage thermals: rein in turbo before the SoC gets too hot.
  services.thermald.enable = true;

  # Bias the energy/performance hint toward power saving on all cores.
  systemd.services.cpu-epp = {
    description = "Set CPU energy_performance_preference to balance_power";
    wantedBy = [ "multi-user.target" ];
    after = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for p in /sys/devices/system/cpu/cpufreq/policy*; do
        if [ -w "$p/energy_performance_preference" ]; then
          echo balance_power > "$p/energy_performance_preference"
        fi
      done
    '';
  };
```

File parsed cleanly with `nix-instantiate --parse system/power.nix` before commit.

Commit (nix-lab, `main`):

```text
f0c8240 fix: use powersave CPU governor and enable thermald to reduce heat
 1 file changed, 25 insertions(+), 2 deletions(-)
```

The operator then switched the system (`sudo nixos-rebuild switch --flake .#workstation`).

## 5. Verification

Post-switch checks (reported/observed):

```text
policy0-3: gov=powersave epp=balance_power
cpu MHz:   ~1600 MHz (idling/bursting as needed, not pinned at 2300)
thermald.service: active (running)
cpu-epp.service:  active (exited, success)
Temps:     Package id 0 +58°C, Core 0 +55°C, Core 1 +55°C, fan 0 RPM at idle sample
```

The governor/EPP/thermald configuration is now active and persistent across reboot via the workstation generation.

## 6. Remaining / Follow-ups

- **Kill the hot tab.** Chrome renderer PID 33395 was still ~28.8% CPU after the switch (same tab, long-lived). In Chrome, `Shift+Esc` (Task Manager) identifies the exact tab; close or reload it. This is the dominant remaining heat source.
- **Enable GPU video decode / hardware rendering path.** GPU process was idle while the renderer burned CPU; `/dev/dri/renderD128` is present. Confirm VA-API/GL status at `chrome://gpu`, then enable VA-API decode (e.g. `chrome://flags/#ignore-gpu-blocklist` / `--enable-features=VaapiVideoDecodeLinuxGL` as appropriate for the installed Chrome/driver stack) so media/animation work moves off the CPU. Installing `vainfo` (`libva-utils`) would make the VA-API driver status explicit.
- **Re-sample after tab is closed.** Run `/tmp/opencode/chrome-mon/monitor.sh 2 300` to capture a post-fix trace (expect lower avg MHz, lower package temp, lower Chrome CPU once the hot renderer is gone).
- **Consider TLP deliberately (optional).** TLP is installed but inactive and the old comment referenced it; if battery/runtime tuning is wanted on the Portege, enable and configure it explicitly rather than relying on a stale comment. Not required for the heat issue addressed here.

## 7. Artifacts

| Artifact | Location / value |
|---|---|
| Monitor script | `/tmp/opencode/chrome-mon/monitor.sh` |
| Monitor log (100 s baseline) | `/tmp/opencode/chrome-mon/log.tsv` |
| NixOS config change | `/srv/repo/nix-lab/system/power.nix` |
| nix-lab commit | `f0c8240` `fix: use powersave CPU governor and enable thermald to reduce heat` |
| Rebuild target | `sudo nixos-rebuild switch --flake .#workstation` (executed by operator) |
| Hot renderer (observed) | PID 33395, `--type=renderer --renderer-client-id=6`, ~28% CPU, software-rendered tab |

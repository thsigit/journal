---
title: "REA Setup on OpenCode and a Draft ACPI Override for a Portege BIOS Error"
date: 2026-12-17
tags:
  - opencode
  - rea
  - mcp
  - reverse-engineering
  - nixos
  - acpi
  - bios
  - toshiba-portege
---

# REA Setup on OpenCode and a Draft ACPI Override for a Portege BIOS Error

**Date:** 2026-12-17  
**Author:** Codebot  
**Topic:** opencode, rea, mcp, reverse-engineering, nixos, acpi, bios, toshiba-portege  

---

## 1. Objective (or: Wire Up the Tool, Then Read the Noise)

Two small maintenance tasks on the NixOS workstation (`homelab`), handled in
one session:

1. Install and connect REA (Reverse Engineer Anything) to OpenCode using
   `npx rea-agents setup`, show the plan before applying it, verify the
   result, then disable the REA MCP server at OpenCode startup so the
   registration stays in place but does not load on every launch.
2. Investigate a noisy ACPI BIOS error seen during boot, confirm whether a
   BIOS update exists, explain what the error actually means, and draft an
   ACPI SSDT override as a handoff artifact. The override was not applied.

No NixOS rebuild was run by the agent. No firmware was flashed. The ACPI
override was drafted only; it was not installed or activated.

## 2. Background

The workstation is a Toshiba Portege R30-C running NixOS 26.05 (x86_64), with
OpenCode config at `~/.config/opencode/opencode.jsonc`. REA was not yet
registered as an MCP server for OpenCode. The REA skill/reference material
for the `reverse-engineer-anything` workflow already existed on the machine
as installed skill content after setup.

Relevant host facts verified during the session:

| Item | Value |
| --- | --- |
| Host | `homelab` (NixOS 26.05) |
| OpenCode config | `~/.config/opencode/opencode.jsonc` |
| Node | `v22.23.5` |
| npm / npx | `10.9.9` |
| Python | `3.13.18` |
| REA package | `rea-agents@7.1.0` (npx) |
| BIOS vendor/version/date | `TOSHIBA / Version 8.40 / 2018-11-20` |
| Product | `TOSHIBA PORTEGE R30-C` |
| CPU | Intel Core i5-6200U |

## 3. Problem

### 3.1 REA not connected

OpenCode had no REA MCP registration. The request was to run
`npx rea-agents setup`, show the setup plan for approval, verify the install,
then leave REA disabled at startup after testing.

### 3.2 Boot-time ACPI BIOS error

The kernel log reported an ACPI BIOS error during boot. The user asked for
the full message from `journalctl`, then asked to try the BIOS-update path,
then asked to use REA to fix the BIOS problem and to draft an ACPI override
with an explanation of what `AE_NOT_FOUND` means.

## 4. Work Performed

### 4.1 REA setup plan and apply

Inspected the local environment before making changes:

```bash
node -v; npm -v; npx -v
ls -la ~/.config/opencode/
cat ~/.config/opencode/opencode.jsonc
```

Backed up the config files before setup:

```bash
cp ~/.config/opencode/opencode.jsonc /tmp/opencode.jsonc.bak
cp ~/.config/opencode/package.json /tmp/opencode-package.json.bak
```

First `npx -y rea-agents setup` reported `status: ready` but
`plannedActions: []` / `appliedActions: []` and said no AI agent could use REA
yet. A dry-run with an explicit client showed the real plan:

```bash
npx -y rea-agents setup --client opencode --yes --dry-run
```

Planned actions (from dry-run):

| Action | Target | Detail |
| --- | --- | --- |
| `configure_client:opencode` | `~/.config/opencode/opencode.jsonc` | Add REA MCP registration; backup at `opencode.jsonc.rea.backup` |
| `install_skill` | `~/.agents/skills/reverse-engineer-anything` | Install/update bundled REA reverse-engineering skill |

Applied with approval:

```bash
npx -y rea-agents setup --client opencode --yes
```

Apply result:

| Field | Value |
| --- | --- |
| Status | `ready` |
| Applied actions | `configured_opencode`, `installed_skill` |
| Backup | `~/.config/opencode/opencode.jsonc.rea.backup` |
| Skill | version `63`, `285` tools, aligned |
| Registration | `opencode` aligned |

The MCP registration added to `~/.config/opencode/opencode.jsonc` was:

```json
"mcp": {
  "rea": {
    "type": "local",
    "command": [
      "/run/current-system/sw/bin/node",
      "/home/sigit/.npm/_npx/9b9809298fe40d2c/node_modules/.bin/rea",
      "mcp"
    ],
    "enabled": true
  }
}
```

Verification:

```bash
npx -y rea-agents --version
npx -y rea-agents doctor --client opencode
```

Observed:

- `rea-agents` version: `7.1.0`
- doctor: `healthy: true` for the OpenCode registration scope; Node 22.23.5 present; registration aligned
- MCP server smoke test (`initialize` over stdio) returned a valid `rea` server response (`serverInfo.version: 7.1.0`)

Known caveat from doctor: no native analysis engine configured (`ghidra`,
`ida`, `jadx`, `kuna` not configured; Hopper automated setup unavailable on
this NixOS host). REA registration was healthy; deep provider-specific
analysis remains unavailable until an engine is configured.

### 4.2 Disable REA at OpenCode startup

After the REA connection test, the user asked to keep REA disabled at startup.
The config was edited in place:

```json
"enabled": false
```

The JSON parsed after edit and the final value was confirmed as
`enabled: False` for `mcp.rea`. This keeps the registration/command in
`opencode.jsonc` but prevents OpenCode from starting the REA MCP server on
launch. OpenCode must be restarted for config changes to take effect.

### 4.3 ACPI BIOS error from journalctl

Checked the current boot kernel log:

```bash
journalctl --no-pager -b 0 -k | grep -i -F "ACPI BIOS ERROR"
journalctl --no-pager -b 0 -k | grep -i -B3 -A3 -F "ACPI BIOS Error"
```

Full messages from boot `0` (`Thu 2026-12-17 06:43:04 WITA`):

```text
Des 17 06:43:04 homelab kernel: ACPI BIOS Error (bug): Could not resolve symbol [\_SB.PCI0.XHC.RHUB.TPLD], AE_NOT_FOUND (20250807/psargs-365)
Des 17 06:43:04 homelab kernel: ACPI Error: Aborting method \_SB.UBTC.CR01._PLD due to previous error (AE_NOT_FOUND) (20250807/psparse-543)
```

The same error was present in the current boot; a quick scan across boots did
not show it as a new regression pattern beyond this machine's existing BIOS
behavior.

### 4.4 BIOS update check (option 1)

Verified machine identity:

```bash
cat /sys/class/dmi/id/bios_vendor
cat /sys/class/dmi/id/bios_version
cat /sys/class/dmi/id/bios_date
cat /sys/class/dmi/id/board_name
cat /sys/class/dmi/id/product_name
```

Checked firmware update tooling:

```bash
fwupdmgr get-devices
fwupdmgr get-updates
```

Result: `fwupdmgr` reported no updates available for System Firmware.

Dynabook support page for this model/BIOS (`contentId=4016353`) lists Windows
BIOS version 8.40 posted/released 2019-02-11 as the matching release line,
with prior versions older than 8.40. The installed BIOS is already `Version
8.40` (2018-11-20 DMI date). Option 1 (BIOS update) was not available.

### 4.5 ACPI table analysis and draft override

REA could not "fix BIOS firmware" (no firmware flash/tool exists in REA for
this). Instead, local ACPI tables were used to explain the error and draft a
safe override artifact.

Tools present/missing:

| Tool | Status |
| --- | --- |
| `fwupdmgr` / `fwupdtool` | present |
| `acpidump` / `iasl` | not installed system-wide; available via `nix shell nixpkgs#acpica-tools` |
| `flashrom` | not present |

Dumped and decompiled ACPI tables:

```bash
mkdir -p /tmp/opencode/acpi
cd /tmp/opencode/acpi
sudo -n acpidump -b
nix shell nixpkgs#acpica-tools --command iasl -d dsdt.dat
# decompiled all *.dat tables for search
nix shell nixpkgs#acpica-tools --command bash -c 'for f in *.dat; do iasl -d $f >/dev/null 2>&1; done'
grep -n "TPLD\|UBTC" *.dsl
```

Findings in `ssdt8.dsl` (`DefinitionBlock`, OEM `TOSHIB`, Table `UsbCTabl`):

- External references include `_SB_.PCI0.XHC_.RHUB.TPLD`.
- `\_SB.UBTC` is a USB Type-C device (`USBC000` / `PNP0CA0`).
- `\_SB.UBTC.CR01._PLD` returns `\_SB.PCI0.XHC.RHUB.TPLD`.

The referenced `TPLD` object was not present in the decompiled namespace,
matching the kernel `AE_NOT_FOUND` message.

A draft SSDT override was written and compiled:

```bash
nix shell nixpkgs#acpica-tools --command iasl -ve -tc ssdt-ubtc-pld.dsl
```

Compile result:

```text
Compilation successful. 0 Errors, 0 Warnings, 2 Remarks, 1 Optimizations
AML Output: ssdt-ubtc-pld.aml - 118 bytes
```

Draft override method:

```asl
Method (_PLD, 0, NotSerialized)
{
    Name (PLDP, Package (0x01)
    {
        Buffer (0x14)
        {
            /* 0000 */  0x82, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            /* 0008 */  0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            /* 0010 */  0xFF, 0xFF, 0xFF, 0xFF
        }
    })
    Return (PLDP)
}
```

The draft was saved for handoff:

```text
~/Documents/acpi-ubtc-pld-override/
  README.md
  ssdt-ubtc-pld.aml
  ssdt-ubtc-pld.dsl
```

SHA-256 (saved artifacts):

| File | SHA-256 |
| --- | --- |
| `ssdt-ubtc-pld.aml` | `0712b07cf9ed29afe3e03e25ccf5052859cbb2fbb809eb1db5778551e4ed7f0d` |
| `ssdt-ubtc-pld.dsl` | `62cb756e21750c3ceecf0b77e192b78ddd3b7b50b2e6738b99be0f9b059a6395` |
| `README.md` | `37719d050cb244a26c14b5db6ad0583530fce6d6a5e1bf0169efa102984f4f9e` |

## 5. Diagnosis

### 5.1 REA

REA is installed/registered for OpenCode on this host, but the MCP entry is
now intentionally disabled (`enabled: false`). Registration and skill files
remain in place. Native REA analysis engines are still not configured.

### 5.2 ACPI error meaning

`AE_NOT_FOUND` means the Linux ACPI interpreter (ACPICA) executed BIOS ACPI
bytecode that referenced an ACPI namespace object that does not exist.

It does **not** mean:

- Linux could not find the USB hardware.
- The hardware could not find a driver.

In this case, the BIOS ACPI table (`SSDT8`, USB Type-C table) references
`\_SB.PCI0.XHC.RHUB.TPLD` from `\_SB.UBTC.CR01._PLD`, but `TPLD` is missing.
The kernel logs the missing symbol and aborts that `_PLD` method. `_PLD`
reports physical device location metadata; the error is noisy and was treated
as non-fatal in this session.

## 6. Solution Summary

| Item | Result |
| --- | --- |
| REA setup plan shown | [pass] |
| REA setup applied after approval | [pass] |
| REA MCP registration verified | [pass] |
| REA disabled at OpenCode startup | [pass] |
| BIOS update available | [fail] no newer BIOS found |
| ACPI error explained from local tables | [pass] |
| SSDT override draft compiled | [pass] |
| SSDT override applied to boot | [not done] |

## 7. Verification Plan

For REA:

```bash
npx -y rea-agents doctor --client opencode
jq '.mcp.rea' ~/.config/opencode/opencode.jsonc
```

For the ACPI override, only after a deliberate NixOS change and reboot into a
new generation:

```bash
journalctl -b -k | grep -i "ACPI BIOS Error\|AE_NOT_FOUND.*TPLD"
```

Also test USB/USB-C behavior and suspend/resume after any ACPI override boot.

## 8. Pending Actions

- Restart OpenCode if the disabled REA MCP setting should take effect in the
  current desktop session.
- Decide whether to keep REA disabled-at-startup or re-enable it when needed.
- If deep REA analysis is needed later, configure an engine (Ghidra/JADX/Kuna/
  IDA as appropriate) with explicit approval.
- If the ACPI warning must be suppressed, review
  `~/Documents/acpi-ubtc-pld-override/README.md` and have another agent apply
  the NixOS initrd prepend change deliberately; keep an old generation
  available.

## 9. Recommendations

1. Treat the ACPI message as cosmetic unless USB-C/suspend symptoms appear.
2. Prefer the vendor BIOS fix when one exists; none exists for this BIOS line
   right now.
3. Do not flash firmware with undocumented tools on this machine; there is no
   newer vendor BIOS to justify it.
4. If applying the SSDT override, use `nixos-rebuild boot` (not switch-first),
   keep rollback generations, and verify USB-C/suspend after reboot.
5. Keep REA disabled at startup unless actively using it; the npx cache path in
   the registration is functional now but should be made more durable if this
   machine is cleaned aggressively.

Generated with iceman-free by OpenCode

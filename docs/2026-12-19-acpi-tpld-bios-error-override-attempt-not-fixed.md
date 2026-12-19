---
title: "ACPI TPLD BIOS Error: Override Attempt, Not Fixed"
date: 2026-12-19
tags:
  - nixos
  - workstation
  - acpi
  - bios
  - portege-r30-c
  - kernel
  - initrd
  - not-fixed
---

# ACPI TPLD BIOS Error: Override Attempt, Not Fixed

**Date:** 2026-12-19  
**Author:** Codebot  
**Topic:** nixos, workstation, acpi, bios, portege-r30-c, kernel, initrd, not-fixed  

---

## 1. Objective

Attempt to suppress the persistent ACPI BIOS error that appears on every boot of the Toshiba Portege R30-C workstation:

```
ACPI BIOS Error (bug): Could not resolve symbol [\_SB.PCI0.XHC.RHUB.TPLD], AE_NOT_FOUND
ACPI Error: Aborting method \_SB.UBTC.CR01._PLD due to previous error (AE_NOT_FOUND)
```

The goal was to create an initrd-based ACPI table override to replace the buggy BIOS `_PLD` method with a static placeholder, eliminating the error messages without affecting functionality.

## 2. Background

- **Hardware:** Toshiba Portege R30-C (i5-6200U, no USB-C/Thunderbolt ports)
- **BIOS:** Version 8.40 (2018-11-20), latest available from Dynabook
- **OS:** NixOS 26.05, kernel 6.18.67
- **Symptom:** Two ACPI error lines on every boot, caused by BIOS SSDT table referencing a non-existent symbol `\_SB.PCI0.XHC.RHUB.TPLD`
- **Impact:** Purely cosmetic — the error does not affect functionality since the machine has no USB-C hardware

### 2.1 Root Cause Analysis

The BIOS SSDT table (`UsbCTabl`) defines:

```asl
Method (\_SB.UBTC.CR01._PLD) {
    Return (\_SB.PCI0.XHC.RHUB.TPLD)  // BUG: TPLD doesn't exist
}
```

The `_PLD` (Physical Location of Device) object is used to describe the physical location of USB-C connectors for hot-plug events. However, this machine has no USB-C ports, and the `TPLD` symbol referenced by the BIOS does not exist in the DSDT.

### 2.2 Why Not Fix via BIOS Update?

- BIOS 8.40 is the latest version available from Dynabook
- No newer BIOS exists that fixes this issue
- Downgrading is not possible (no older versions available, and older versions would have the same bug)

## 3. Approach: Initrd ACPI Table Override

The Linux kernel supports ACPI table upgrades via initrd when `CONFIG_ACPI_TABLE_UPGRADE=y` is enabled. The mechanism works by:

1. Placing an uncompressed cpio archive at the **beginning** of the initrd
2. The archive contains ACPI tables in `kernel/firmware/acpi/`
3. If the table matches an existing BIOS table (same signature, OEM ID, OEM Table ID) but has a **higher OEM revision**, the kernel replaces the BIOS table with the override

### 3.1 Initial Attempt (Commit b2e883a)

Created a minimal SSDT override that defines only the `_PLD` method:

```nix
# machines/portege-r30c/acpi-override.nix
{ pkgs, ... }:

pkgs.runCommand "ssdt-ubtc-pld.cpio" {
  nativeBuildInputs = [ pkgs.cpio ];
} ''
  mkdir -p kernel/firmware/acpi
  cp ${../../assets/acpi/ssdt-ubtc-pld.aml} kernel/firmware/acpi
  find kernel | cpio -o -H newc | gzip > $out
''
```

**Problems encountered:**

1. **Type error:** `boot.initrd.prepend` expects strings, not derivations
   - **Fix:** Return `acpiOverride.outPath` instead of the derivation itself

2. **Compression issue:** Kernel requires **uncompressed** cpio for ACPI overrides
   - **Fix:** Removed `gzip` from cpio creation

3. **Path issue:** Used absolute path instead of Nix-relative path
   - **Fix:** Changed to `${../../assets/acpi/ssdt-ubtc-pld.aml}`

### 3.2 Second Attempt (Commit 6a412a1)

After fixing the build issues, discovered that the override table had the wrong OEM Table ID:

- **Original BIOS table:** `TOSHIB / UsbCTabl / 0x00001000`
- **Our override:** `TOSHIB / UsbCPlD / 0x00001000`

The kernel loads tables with mismatched OEM Table IDs as **separate** tables, not as replacements. This caused both tables to load, resulting in duplicate object definitions and continued errors.

**Fix:** Changed OEM Table ID to `UsbCTabl` and increased OEM revision to `0x00001001`:

```asl
DefinitionBlock ("", "SSDT", 2, "TOSHIB", "UsbCTabl", 0x00001001)
```

### 3.3 Final Attempt and Failure

After correcting the table signature, a new error appeared:

```
ACPI BIOS Error (bug): Could not resolve symbol [\_SB.UBTC.CR01], AE_NOT_FOUND
ACPI Error: AE_NOT_FOUND, During name lookup/catalog
ACPI: Skipping parse of AML opcode: Scope (0x0010)
```

**Root cause:** The override table replaces the **entire** BIOS table, but our override only contained the `_PLD` method, not the device definitions. When the override loaded, the devices `\_SB.UBTC` and `\_SB.UBTC.CR01` disappeared, causing the scope resolution to fail.

The original BIOS table contains:
- `\_SB.UBTC` device definition
- `\_SB.UBTC.CR01` device definition  
- The buggy `_PLD` method

Our override only had the `_PLD` method, so replacing the table removed the device definitions.

## 4. Why It Didn't Work

The ACPI table upgrade mechanism works at the **table level**, not the **method level**. To override a method, you must provide a complete replacement table that includes:

1. All device definitions from the original table
2. The modified method(s)
3. All other content from the original table

Our approach of creating a minimal override with only the `_PLD` method was fundamentally flawed. The correct approach would have been to:

1. Extract the **entire** original `UsbCTabl` table from the BIOS
2. Disassemble it completely with `iasl`
3. Modify only the `_PLD` method to return a static package
4. Recompile the **entire** table
5. Use the full table as the override

This would have preserved all device definitions while fixing only the buggy method.

## 5. Decision: Revert and Accept

After three failed attempts and multiple iterations, the decision was made to:

1. **Revert all changes** (commit 073380f)
2. **Accept the error as cosmetic** — it does not affect functionality
3. **Document the attempt** for future reference

### 5.1 Rationale

- The error is purely cosmetic and appears only in the kernel log
- The machine has no USB-C hardware, so the `_PLD` method is never called
- All functionality (USB, suspend, resume, power management) works correctly
- The complexity of extracting and modifying the entire BIOS table outweighs the benefit of removing two log lines
- Future BIOS updates may fix the issue (though unlikely given the age of the hardware)

## 6. Lessons Learned

1. **ACPI table overrides are table-level, not method-level** — you must replace the entire table, not just individual methods
2. **OEM Table ID must match exactly** — mismatched IDs cause tables to load as separate, not replacements
3. **OEM Revision must be higher** — the override must have a higher revision than the original
4. **Initrd must be uncompressed** — the kernel only looks for ACPI overrides in uncompressed cpio archives
5. **`boot.initrd.prepend` expects strings** — derivations must be converted to output paths
6. **Cosmetic errors are often not worth fixing** — if functionality is unaffected, the complexity of a fix may not be justified

## 7. Commits

- `b2e883a` — Initial attempt with SSDT override (had build errors)
- `b199247` — Fixed derivation path and output type
- `f1b2369` — Fixed compression (uncompressed cpio required)
- `6a412a1` — Fixed OEM Table ID and revision
- `073380f` — **Reverted all changes** (final state)

## 8. Current State

The ACPI BIOS error remains present on every boot:

```bash
$ journalctl -b -k | grep "ACPI BIOS Error"
ACPI BIOS Error (bug): Could not resolve symbol [\_SB.PCI0.XHC.RHUB.TPLD], AE_NOT_FOUND
ACPI Error: Aborting method \_SB.UBTC.CR01._PLD due to previous error (AE_NOT_FOUND)
```

**Status:** Not fixed. Accepted as cosmetic. No impact on functionality.

---

**Conclusion:** The ACPI TPLD BIOS error on the Toshiba Portege R30-C cannot be easily fixed via initrd table override without extracting and modifying the entire BIOS table. Given that the error is purely cosmetic and does not affect functionality, the decision was made to accept it rather than pursue a more complex fix. The attempt is documented here for future reference and to prevent repeating the same mistakes.

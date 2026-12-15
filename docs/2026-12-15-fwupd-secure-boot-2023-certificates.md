---
title: "fwupd Secure Boot 2023 Certificates on a 2018 Toshiba Firmware"
date: 2026-12-15
tags:
  - nixos
  - homelab
  - workstation
  - fwupd
  - secure-boot
  - uefi
  - toshiba
  - certificates
  - dbx
---

# fwupd Secure Boot 2023 Certificates on a 2018 Toshiba Firmware

## 1. Objective

- Investigate and decide on three pending fwupd Secure Boot database updates on the Toshiba Portege R30-C workstation (host `homelab`, i5-6200U, BIOS 8.40 dated 2018-11-20, fwupd 2.1.4, NixOS generation 304 throughout this session), first surfaced by a manual Discover launch during the earlier KDE optimisation session.
- Assess read-only first, present a plan, and apply nothing without an explicit operator go-ahead. Every `fwupdmgr` install/update and every reboot in this session was run by the operator; verification between stages was read-only efivar, `fwupdmgr`, and `bootctl` inspection.
- Apply the updates one at a time, rebooting and verifying after each, because these writes go to UEFI NVRAM: they persist across NixOS generations and cannot be rolled back by generation rollback. The dbx list in particular is upgrade-only in fwupd.

Pending items at session start, as surfaced in Discover and confirmed in LVFS metadata:

- Microsoft KEK CA 2011 -> 2023 (LVFS 113928, KEK-Dynabook.cab, signed by Toshiba Corporation Platform Root 2012).
- Microsoft UEFI CA 2011 -> 2023 in db (LVFS 116503, DBUpdate-3P2023_OROM2023.cab).
- Microsoft UEFI dbx 20230501 -> 20260402 (LVFS 143971, High urgency).

A fourth item appeared mid-session once the KEK step succeeded (dbx 20260707, LVFS 150556, signed by the new 2023 KEK) and was decided separately; see section 5.4.

## 2. Starting state (verified, not assumed)

The initial brief contained four premises that direct inspection contradicted. Recording them matters because each one changes the risk assessment.

### 2.1 Secure Boot was disabled, not enabled

- `SecureBoot` efivar = 0, `SecureBootEnable` = 0, `SetupMode` = 0 (a PK is enrolled, so this is User Mode, not Setup Mode).
- Kernel log at boot: "Secure boot disabled". `bootctl status` reports "Secure Boot: disabled". There is no `/sys/kernel/security/lockdown` file.
- `fwupdmgr security` reported HSI:0 with "UEFI secure boot: Disabled", "UEFI db: Invalid", and kernel lockdown Unknown. Those runtime failures follow from Secure Boot being off; they are not independent faults. HSI:0, "UEFI bootservice variables: Locked", and a Valid platform key did match the brief (authenticated runtime variable writes are in principle permitted).

Consequence: with Secure Boot off, PK/KEK/db/dbx contents are not enforced at boot, so no database update in this session could block the then-current boot chain by content. The residual risk was the firmware authenticated-variable write itself on 2018 EDK II firmware with no LVFS test reports for this model.

### 2.2 The bootloader was unsigned systemd-boot, not GRUB via shim

- `BootCurrent` was 0005 "Linux Boot Manager" -> `/EFI/systemd/systemd-bootx64.efi` (systemd-boot 260.5). `bootctl` confirmed current entry `nixos-generation-304.conf`; the loader entries load the kernel `.efi` stub and initrd from `/EFI/nixos/`.
- No shim binary exists anywhere on the ESP. `/EFI/BOOT/BOOTX64.EFI` is a byte-identical copy of systemd-boot.
- Boot0004 "NixOS-boot" `grubx64.efi` (and `/boot/grub/x86_64-efi/grub.efi`) are unsigned leftovers dated 2026-08-06, not the current chain.
- Authenticode certificate tables were absent (PE security directory zero) in systemd-boot, both GRUB copies, and the kernel bzImage.efi; the initrd.efi file is not a PE image at all. If Secure Boot were enabled in firmware, nothing on this ESP would boot. Enabling Secure Boot is therefore a separate signed-bootloader project (for example lanzaboote with a custom key, or a Microsoft-signed shim chain) and was explicitly kept out of scope here.
- The on-disk `/etc/nixos/configuration.nix` is a stale stock file (hostname `nixos`, dated 2026-08-04) that does not describe the running `nixos-system-homelab-26.05` system, so it was not used as evidence. Runtime sources were efivars, `efibootmgr`, `bootctl`, the ESP contents, and the loader entries.

### 2.3 Starting PK/KEK/db/dbx inventory (parsed from efivars)

- PK (1 cert, 1139 bytes payload): Toshiba Corporation Platform Root 2012, 2012-08-10 to 2027-08-10. SHA256 fingerprint A5:34:62:62:BB:97:C7:92:84:F9:16:98:20:C7:DE:85:A0:E2:C2:0A:91:52:6B:0B:D9:38:52:FD:C8:B9:AB:4F.
- KEK (2 certs, 2678 bytes): Microsoft Corporation KEK CA 2011 (expired 2026-06-24) and Toshiba Corporation KEK CA 2012 (to 2027-08-10).
- db (4 certs, 5406 bytes): Microsoft Windows Production PCA 2011 (expired 2026-10-19), Microsoft Corporation UEFI CA 2011 (expired 2026-06-27), Toshiba Corporation Utility CA 2012 (to 2027-08-10), and Toshiba Corporation Utility CA2 2012 (to 2027-08-27).
- dbx (423 SHA256 hash entries in 5 lists of 77+6+184+5+151, 0 certs, 20444 bytes payload): fwupd version 20230501.

No LUKS volume exists on this machine (plain ext4/vfat), so no TPM-sealed or BitLocker secret was exposed to PCR changes from these updates.

### 2.4 The KEK update was not offered by fwupd 2.1.4

`fwupdmgr get-updates` (daemon) and `fwupdtool get-updates` (standalone engine) both listed only the db and dbx updates; both KEK CA devices appeared under "no available firmware updates", including in JSON output and with an explicit device argument. Yet `fwupdmgr get-releases` for the Microsoft KEK device showed LVFS 113928, and the cached LVFS metadata matched this machine exactly to PK level: component `com.microsoft.kek.dynabook.97b31aec.firmware` provides the enrolled MS KEK GUID `dfa66406-6568-5bdf-bb8e-b53ddb4be4cf` and requires PK GUID `c9fa9509-ce31-5ff1-a3d3-d92d0f81d9dd` (the CRT_97B31AEC... GUID of the enrolled Toshiba Platform Root 2012).

The observable device difference was that the Microsoft KEK device lacks the "supported" (Supported on remote server) flag carried by the db and dbx devices. The root cause was not proven read-only, but engine-level invisibility (daemon and standalone agree) plus the earlier Discover sighting matches the known pattern in fwupd issues 8971 and 9056, where a GUI showed a KEK update that CLI get-updates did not. Practical consequence recorded at the time: a bare `fwupdmgr update` would have applied db+dbx and silently skipped KEK.

## 3. Background: the Microsoft 2011-to-2023 rotation

- The expiring certificates are exactly the ones in section 2.3: Microsoft KEK CA 2011 (2026-06-24), Microsoft UEFI CA 2011 (2026-06-27), and Microsoft Windows Production PCA 2011 (2026-10-19). On the session date (2026-12-15) the first two had been expired for roughly six months and the third for roughly two months.
- Expiry is not revocation. Per Microsoft's 2026 Linux transition guidance, UEFI image validation checks whether a signing certificate is present in db and absent from dbx; it does not check certificate validity dates. There is no plan to revoke the Microsoft UEFI CA 2011, and Microsoft explicitly advises not removing it from db. Existing 2011-signed shims therefore keep booting on systems that still trust the 2011 CA.
- The failure mode is a trust mismatch, not the expiry date: a future bootloader signed only by Microsoft UEFI CA 2023 will not boot on a firmware db that trusts only the 2011 CA, and vice versa. With both CAs in db, either signature boots. Microsoft returned dual-signed (2011+2023) shim binaries from October 2025, transitioned Hardware Dev Center signing on 2026-06-26, and after the 2011 expiry can sign new artifacts only with the 2023 certificates.
- The 2023 replacements split roles: Microsoft UEFI CA 2023 (third-party UEFI bootloaders) and Microsoft Option ROM UEFI CA 2023 (option ROMs) in db, Microsoft Corporation KEK 2K CA 2023 in KEK (authorises future db/dbx updates), and Windows UEFI CA 2023 in db (replaces Windows Production PCA 2011 for the Windows boot loader; fwupd does not add this one on a single-boot Linux system, and none of the updates here enrols it).
- All three original updates are authenticated appends, not replacements. The db update is signed by the old KEK CA 2011, so it can apply before any KEK rotation. The KEK update is signed by the OEM PK (here, Toshiba Platform Root 2012), so KEK packages are per-PK vendor-specific. Future dbx packages signed only by the 2023 KEK cannot apply until KEK 2023 is enrolled - which is why a second dbx stream (`com.microsoft.dbx.x64-kek2023`) already existed in LVFS metadata.

## 4. Decisions

- **Staged, per-device, operator-run.** Order: db (116503), then dbx (143971), then KEK (113928) as a separate decision, then the newly unlocked dbx (150556) as its own decision. Rationale: prove the Toshiba firmware's authenticated-append path with the two normally offered, old-KEK-signed updates before attempting the PK-signed KEK append that fwupd would not offer. Microsoft fleet guidance lists KEK first for serviceability, but that assumes a normally offered KEK package; here the abnormal offering status justified proving the mechanism first. A bare `fwupdmgr update` was rejected for the session: it would have combined db+dbx with no per-step attribution and silently skipped KEK.
- **Guardrails throughout:** AC power (fwupd report metadata recorded 90% battery on AC during the updates); pre-update snapshots of `fwupdmgr get-devices` in the home directory before each stage; answer y only to the exact expected version prompt; on any write failure, stop with no `--force`, no retry, no Secure Boot key clearing, and no Setup Mode entry (firmware key clearing on this model could wipe PK/KEK/db/dbx enrolments, including any 2023 certs just gained, and its exact behaviour is unverified). Secure Boot was not to be enabled in firmware at any point in this session.
- **KEK path:** Discover GUI first (it originally surfaced the item), explicit CLI install second, deferral third. See section 5.3 for the outcome of each.
- **Step 4 (dbx 20260707)** was treated as a new decision, not an automatic consequence of the KEK step, because it sits outside the original three items and is a further one-way dbx append.

## 5. Work performed

All `fwupdmgr` commands below were run by the operator. Timestamps from fwupd history are UTC; boot times are WITA (UTC+8). The running generation stayed 304 with the same systemd-boot entry at every boot in this session, which is itself the demonstration that NVRAM changes persist independently of NixOS generations.

### 5.1 Stage 1: db update (LVFS 116503)

```bash
sudo fwupdmgr update 5bc922b7bd1adb5b6f99592611404036bd9f42d0
```

Result: history Success, UEFI CA 2011 -> 2023, last modified 02:36:27 UTC; system booted 10:37 WITA. Efivar verification: db payload 5406 -> 8401 bytes, 4 -> 6 certs. The four original certs are unchanged (fingerprints identical); added Microsoft UEFI CA 2023 (2023-06-13 to 2038-06-13, SHA256 F6:12:4E:34:12:5B:EE:3F:E6:D7:9A:57:4E:AA:7B:91:C0:E7:BD:9D:92:9C:1A:32:11:78:EF:D6:11:DA:D9:01) and Microsoft Option ROM UEFI CA 2023 (2023-10-26 to 2038-10-26, SHA256 E5:BE:3E:64:C6:E6:6A:28:14:57:EC:DE:CE:0D:6D:07:87:57:7A:AD:2A:3A:01:44:26:2C:10:C1:4B:A8:D8:F1). `get-updates` no longer offered the db update. This also proved the generic "Permission denied with Secure Boot disabled" failure seen on some other firmware (fwupd issue 9304) does not occur for KEK-signed appends on this Toshiba firmware.

### 5.2 Stage 2: dbx update (LVFS 143971)

```bash
sudo fwupdmgr update 362301da643102b9f38477387e2193e57abaa590
```

Result: history Success, dbx 20230501 -> 20260402, last modified 02:42:04 UTC; system booted 10:42 WITA. Efivar verification: dbx 423 -> 495 hash entries (one new list of 72), payload 20444 -> 23928 bytes (+3484 = 28-byte list header + 72*48). The release adds revocations including CVE-2026-8863 entries (Baramanudi Management Suite, EAZ EasyFix, Finland Matriculation Examination Board, NTC IT ROSA Linux, PC-Doctor, Spyrus WTGCreator, WhiteCanyon blancco, and ancient OpenSUSE/Oracle/Red Hat shims). The device flag "Only version upgrades are allowed" and minimum version 20260402 now apply. KEK (2 certs) and db (6 certs) were unchanged by this stage.

### 5.3 Stage 3: KEK update (LVFS 113928) - Discover, then explicit install

Discover was relaunched manually with `plasma-discover` (the notifier autostart remains masked, as documented in the KDE optimisation post of the same date). It offered no items. Read-only re-verification confirmed nothing had changed: history still showed only Stages 1-2, `get-updates` reported "No updates available", KEK efivar still held exactly the original 2 certs (2678 bytes), and LVFS 113928 remained visible via `get-releases`. No alternative GUI client (gnome-firmware, fwupd-gui) is installed on this system.

With the GUI path exhausted, the operator ran the explicit install that bypasses the get-updates filter for the PK-matched release:

```bash
sudo fwupdmgr install b7a1d3d90faa1f6275d9a98da4fb3be7118e61c7 2023
```

Result: history Success, KEK CA 2011 -> 2023, last modified 03:02:48 UTC; system booted 11:03 WITA. Efivar verification: KEK payload 2678 -> 4184 bytes, 2 -> 3 certs. The two original certs are unchanged; added Microsoft Corporation KEK 2K CA 2023 (2023-03-02 to 2038-03-02, SHA256 3C:D3:F0:30:9E:DA:E2:28:76:7A:97:6D:D4:0D:9F:4A:FF:C4:FB:D5:21:8F:2E:8C:C3:C9:DD:97:E8:AC:6F:9D). Immediately afterwards the dbx device gained GUID `d07ff664-b0e1-5f4e-a723-d7fbcbfcb94f` (CRT_3CD3F030... of the new KEK cert) and `get-updates` offered exactly one item: dbx 20260707. That is the functional proof that the KEK enrolment registered with the firmware and with fwupd's device matching.

### 5.4 Stage 4: dbx 20260707 (LVFS 150556) - applied, but recorded as Failed

```bash
sudo fwupdmgr update 362301da643102b9f38477387e2193e57abaa590
```

Expected prompt was 20260402 -> 20260707 only, and that is what was applied (release adds New Horizon Datasys Inc and EAZ Solution Inc entries; tested on RHEL 10 Lenovo and Ubuntu 24.04 ThinkPad X9-15 Gen 1 hardware, no Toshiba report). fwupd history then recorded:

```text
Update State: Failed
Update Error: failed to run update on reboot: expected 20260707 and got (null)
```

At the upload prompt fwupd itself linked its triaged issue "LVFS Triaged Issue: dbx does not apply on reboot" (tags: plugin uefi_dbx, error pattern "failed to run update on reboot: expected * and got *"; summary: some system firmware does not accept a new dbx update; suggested solution: update BIOS or contact the OEM).

Direct efivar evidence says the generic summary does not describe this machine:

- After the first post-update boot (11:19 WITA) and again after a second confirmatory reboot (11:23 WITA), the dbx efivar reads 497 entries / 24052 bytes: the original 423, Stage 2's 72, and a new final list (ESL#6) of exactly 2 hashes (86a9482509a434ca61ea4d12b6010a9013e5d3fbff09b14799ebc87c124bcff0 and 2ea557c44b83c0ad6b71efb7edcc18b6337ad1c1d682155dd9451b051b62ff40 - the second matching the LVFS 150556 device checksum). Payload growth 23928 -> 24052 is exactly 28 + 2*48.
- `fwupdmgr get-devices` reports UEFI dbx Current version 20260707, Minimum Version 20260707, and `get-updates` lists UEFI dbx among devices with the latest version, ending in "No updates available".
- The Failed history record persists unchanged across the second reboot (flagged "Reported to remote server" after the operator uploaded the failure report and declined automatic future uploads). The second reboot therefore neither applied anything new nor rewrote the record, as expected: the on-reboot verification runs once, when the result is finalised.

Conclusion recorded for this session: Stage 4 functionally applied in firmware NVRAM - which also proves the newly enrolled Microsoft KEK 2K CA 2023 is accepted by this firmware for dbx servicing - while fwupd 2.1.4's post-reboot version verification produced a false Failed (a `(null)` version lookup) for the KEK-2023 dbx stream. The Failed history entry is left in place as the audit trail alongside the correct efivar state; the update was not retried (get-updates already reports the device as latest) and results were not cleared. NVRAM headroom was never a factor: fwupd report metadata showed roughly 53 KB of efivars space free after the KEK step.

## 6. Verification summary

- Boots after each stage (all generation 304, same systemd-boot entry, Secure Boot still disabled): 10:37 (post-db), 10:42 (post-dbx 20260402), 11:03 (post-KEK), 11:19 (post-dbx 20260707), 11:23 (confirmatory second reboot, no state change).
- Efivar cert/hash counts verified read-only after every stage; final `get-updates` (JSON) offers no updates.
- Desktop session came up after every reboot. Deskflow was confirmed working in words after the final reboot (GUI and deskflow-core client processes running, client stays connected); its GUI label continues to read "connecting" instead of "Connected" while connected. That cosmetic label mismatch has no plausible connection to NVRAM database changes made with Secure Boot disabled and is recorded here only as an unrelated open Deskflow UI issue.
- No NixOS configuration was changed in this session, no generation was switched, and no git commit was made by the assistant. All firmware writes and reboots were operator-run.

## 7. Final state

| Variable | Contents | Payload |
| --- | --- | --- |
| PK | 1 cert: Toshiba Platform Root 2012 (to 2027-08-10) | 1139 bytes |
| KEK | 3 certs: MS KEK CA 2011 (expired 2026-06-24, retained), Toshiba KEK CA 2012 (to 2027-08-10), MS KEK 2K CA 2023 (to 2038-03-02) | 4184 bytes |
| db | 6 certs: MS Windows Production PCA 2011 (expired 2026-10-19, retained), MS UEFI CA 2011 (expired 2026-06-27, retained), Toshiba Utility CA 2012, Toshiba Utility CA2 2012 (to 2027), MS UEFI CA 2023, MS Option ROM UEFI CA 2023 (to 2038) | 8401 bytes |
| dbx | 497 SHA256 hashes in lists of 77+6+184+5+151+72+2; fwupd version 20260707 (minimum 20260707) | 24052 bytes |
| SecureBoot | 0 (disabled); SetupMode 0 | - |

## 8. Residuals and follow-ups

1. **Secure Boot remains disabled.** The 2023 db/KEK enrolments remove the firmware-trust obstacle, but the boot chain is still unsigned systemd-boot plus an unsigned kernel/initrd. Do not flip the firmware Secure Boot toggle until a signed chain exists (for example lanzaboote with an enrolled custom key, or a Microsoft-signed shim carrying this system's configuration). That is a separate project with its own bricking risks and tests.
2. **Windows UEFI CA 2023 is not enrolled.** The expired Windows Production PCA 2011 remains in db. This is immaterial on this single-boot NixOS system; if Windows dual-boot is ever added, Windows servicing (or a dual-boot-aware fwupd path) must supply it, and the Windows boot loader must then be checked against the current dbx.
3. **Toshiba certificate horizon.** Every Toshiba-issued cert here (PK, KEK, both Utility CAs) expires between 2027-08-10 and 2027-08-27 (the PK and Toshiba KEK CA on 2027-08-10, Utility CA2 last on 2027-08-27). There is no fwupd path to update the PK. Before that horizon, check whether Dynabook/Toshiba publishes PK-signed successor packages or a BIOS update; after it, the ability to enrol further KEK-signed updates may depend on firmware handling of the expired PK signature.
4. **fwupd 2.1.4 quirks observed on this hardware:** (a) KEK 2023 invisible to both CLI get-updates and Discover despite a PK-exact LVFS match, worked around by explicit `fwupdmgr install <device> 2023`; (b) KEK-2023-stream dbx recorded as Failed on reboot verification despite correct efivar contents. Both patterns are consistent with already-triaged upstream issues; the operator uploaded LVFS success/failure reports for all four stages during the session and declined automatic future uploads.
5. **Irreversibility stands.** All four appends persist in NVRAM across generations and reinstalls. There is no fwupd downgrade for dbx (upgrade-only, minimum version now 20260707) and no fwupd removal path for the appended db/KEK certificates; removal would mean clearing Secure Boot keys in firmware setup, with unverified consequences on this model. Treat the current enrolments as permanent unless firmware itself is reset.

## 9. References

- LVFS releases applied: 116503 (DBUpdate-3P2023_OROM2023.cab), 143971 (dbx 20260402), 113928 (KEK-Dynabook.cab), 150556 (DBXUpdate-20260707-x64.cab, component com.microsoft.dbx.x64-kek2023).
- Microsoft, Secure Boot 2023 Certificate Transition Guidance for Linux Distributions: https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/linux-distribution-guidance-handling-2023keys?view=windows-11
- Microsoft Support, Windows Secure Boot certificate expiration and CA updates: https://support.microsoft.com/en-us/servicing/os/secure-boot/2025/06/windows-secure-boot-certificate-expiration-and-ca-updates
- fwupd UEFI database documentation: https://fwupd.github.io/libfwupdplugin/uefi-db.html
- fwupd wiki, LVFS Triaged Issue: dbx does not apply on reboot: https://github.com/fwupd/fwupd/wiki/LVFS-Triaged-Issue:-dbx-does-not-apply-on-reboot
- fwupd issues 8971 and 9056 (KEK/DB updates not shown by CLI while visible in a GUI, manual install workaround).

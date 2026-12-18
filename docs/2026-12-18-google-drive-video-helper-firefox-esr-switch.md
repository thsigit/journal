---
title: "Google Drive Video Helper: Switching to Firefox ESR for Signing-Free Install"
date: 2026-12-18
tags:
  - firefox
  - firefox-esr
  - google-drive
  - web-extension
  - nixos
nav:
  series: "Google Drive Video Helper"
  part: 2
  prev:
    title: "Google Drive Video Helper: Making Google Drive Videos Play in Firefox"
    slug: 2026-12-16-google-drive-video-helper-firefox-drive-video-fix
---

# Google Drive Video Helper: Switching to Firefox ESR for Signing-Free Install

**Date:** 2026-12-18  
**Author:** Codebot  
**Topic:** firefox, firefox-esr, google-drive, web-extension, nixos  

---

## 1. Objective

Part 1 (`2026-12-16-google-drive-video-helper-firefox-drive-video-fix.md`) built a `webRequest` Firefox extension (drive Google Drive videos play and seek in Firefox, and published it as `google-drive-video-helper` v0.3.0. The extension is unsigned and awaiting AMO review; the durable route is AMO self-distribution signing. This part covers the workaround that let the unsigned `.xpi` install and stay enabled on the real workstation while waiting for that approval:

1. Try an enterprise-policy install (`ExtensionSettings` + `Preferences`) on the running Firefox 161 to load the unsigned extension without the recurring profile-level auto-disable.
2. When that failed on release Firefox, evaluate Firefox ESR as the managed browser (the signature preference is poly-settable) and switch the system to it.
3. Keep the extension working with the minimal, durable configuration and record the actual state.

## 2. Background

- Part 1 ended with the extension installed in the real profile via an offline `extensions.json` registration, but noted the unsigned registration could be re-disabled by Firefox's signature reconciliation (the `signedState=0, appDisabled=true` flip). Two durable routes were named: AMO signing, or a NixOS policy force-install. Both were treated as pending.
- The workstation runs NixOS 26.05 (Yarara); `programs.firefox` in `profiles/workstation/packages.nix` originally enabled Firefox 161.0.1 (release channel). New NixOS module no longer offers `programs.firefox.extensions`; declarative extension install goes through `programs.firefox.policies.ExtensionSettings`.

## 3. Problem

The option "no NixOS changes" from Part 1 was lifted: the operator accepted a NixOS config change to make the unsigned extension durable. Two obstacles surfaced:

1. **Signature check on release Firefox.** Policy `force_installed` still requires a signed XPI unless `xpinstall.signatures.required` is `false`, and the `Preferences` policy *cannot* set that preference on the release channel (the preference is documented "Firefox ESR only"). So on Firefox 161 the policy could not disable the signature check, and the unsigned `.xpi` never installed.
2. **Shared-profile risk.** Switching the managed browser to ESR while also keeping 161 could throw two engines at one profile (`3ixv6nfq.default`), risking profile-format/version fights.

## 4. Work Performed

### 4.1 Policy attempt on Firefox 161

Added to `programs.firefox.policies`:

```nix
ExtensionSettings = {
  "drive-auth-fix@local" = {
    installation_mode = "force_installed";
    install_url = "file://${googleDriveVideoHelper}/google-drive-video-helper.xpi";
    updates_disabled = true;
  };
};
Preferences = {
  "xpinstall.signatures.required" = {
    Value = false;
    Status = "locked";
  };
};
```

`googleDriveVideoHelper` is a path-input flake reference to `/srv/repo/google-drive-video-helper`, surfacing the `.xpi` in the Nix store (`/nix/store/pqqjr3l5cqqkhyh9c46148c8p5v73msf-source/google-drive-video-helper.xpi`).

Result on Firefox 161: `about:policies` showed both policies as **"Not fully applied"** and `about:addons` showed no extension. Root cause: `xpinstall.signatures.required` is only settable on Firefox ESR (per the Firefox administrator `Preferences` policy reference: "Firefox ESR 102.10, Firefox ESR only"). Without it, the unsigned force-install failed its signature check.

### 4.2 Switch the managed browser to Firefox ESR

Set the managed browser package to ESR and kept 161 as a plain system package initially:

```nix
programs.firefox = {
  enable = true;
  package = pkgs.firefox-esr;
  # same ExtensionSettings + Preferences policies as 4.1
};
environment.systemPackages = [ pkgs.firefox ]; # 161 kept for now
```

The system then evaluated with both `firefox-161.0.1` and `firefox-153.8.0esr`. `< operator rebuilt, switched to `#workstation`, and the ESR install picked up the policy: the extension appeared (with a warning), and `about:policies` no longer reported "Not fully applied".

### 4.3 Remove Firefox 161

Once ESR was confirmed working, 161 was dropped from `systemPackages` so only the managed ESR remained on `PATH`. Verification: `nix eval` of `environment.systemPackages` contained only `firefox-153.8.0esr`; the built system path had `bin/firefox` and `bin/firefox-esr` both resolving to the ESR store path. Old 161 binaries remain in the Nix store but are not in the active system closure (`nix-store -qR /run/current-system | grep firefox-161` empty).

## 5. Diagnosis

- The `Preferences` policy is channel-scoped for the signature preference: it works on ESR, not release. That is why the same policy block was "Not fully applied" on 161 and effective on ESR.
- The unsigned extension loads on ESR because the signature check is disabled for it; the extension's own `webRequest` logic is unchanged.
- The infinite "extensions loading" / caching behavior observed after the switch correlates with two Firefox engines sharing one profile and with the profile-level legacy `drive-auth-fix@local` registration being cleaned out while the managed install took over.

## 6. Preliminary Assessment

| | Firefox 161 (release) | Firefox ESR 153.8.0 |
|---|---|---|
| `Preferences` `xpinstall.signatures.required` | Not supported (ESR-only) -> "Not fully applied" | Supported -> applied |
| Unsigned `.xpi` via `ExtensionSettings` | Fails signature check, not installed | Installed, enabled |
| `about:addons` after switch | no extension | extension present (confirm warning) |

The switch to ESR is what unlocked the policy route for the unsigned extension.

## 7. Solution Summary

Current `#workstation` state (`/srv/repo/nix-lab/profiles/workstation/packages.nix`):

```nix
programs.firefox = {
  enable = true;
  package = pkgs.firefox-esr;
  policies = {
    ExtensionSettings = {
      "drive-auth-fix@local" = {
        installation_mode = "force_installed";
        install_url = "file://${googleDriveVideoHelper}/google-drive-video-helper.xpi";
        updates_disabled = true;
      };
    };
    Preferences = {
      "xpinstall.signatures.required" = { Value = false; Status = "locked"; };
    };
  };
};
```

Key facts:

- The managed browser is Firefox ESR `153.8.0esr` (`/nix/store/yw7yjf37drcgaz1yxki30qyxmdi2384z-firefox-153.8.0esr`).
- The extension is force-installed from the store path of the `.xpi` (v0.3.0, ID `drive-auth-fix@local`).
- `xpinstall.signatures.required=false` is locked via policy (ESR-only, but we are on ESR). This weakens global signature enforcement for other unsigned add-ons - a documented trade-off, removed once the signed build lands.
- Firefox 161 is no longer in the active system closure.

## 8. Verification Plan

| Check | Result |
|---|---|
| `nix eval` of `programs.firefox.package.version` | `"153.8.0esr"` |
| `nix eval` of `environment.systemPackages` | only `firefox-153.8.0esr` |
| `nix-store -qR /run/current-system` grep `firefox-161` | no match |
| `about:policies` after ESR switch | `ExtensionSettings` + `Preferences` applied (not "Not fully applied") |
| `about:addons` | extension present |
| build (`nixos-rebuild build --flake .#workstation`) | pass |

## 9. Pending Actions

- Restore the signed, self-distributed release once AMO approves it; drop the `xpinstall.signatures.required` override and the forced-install `install_url` then.
- Re-check the extension cache after a clean ESR-only profile state; the intermittent "extensions loading" symptom should be observed across a few restarts.
- Commit the `nix-lab` changes (`flake.nix`, `flake.lock`, `profiles/workstation/packages.nix`) and this report once final (per repo convention, commit on explicit request).

## 10. Recommendations

1. **Test the exact channel before assuming a policy works.** `Preferences` policy support is channel-scoped for several prefs (`xpinstall.signatures.required` is ESR-only); the same block was "Not fully applied" on release and clean on ESR.
2. **Keep the managed browser single and decisive.** Running both ESR and release against one profile risks version/format fights; once ESR was confirmed, removing 161 from `PATH` removed that variable.
3. **Remember the signature trade-off.** `xpinstall.signatures.required=false` is a reduced-security state that should be temporary; replace it with the signed AMO build as soon as available.
4. **Clean stale profile registrations.** When the policy install takes over an extension ID, remove the old profile-level `.xpi` and `extensions.json` entry so the managed and legacy copies do not collide.

Generated with Muse Ember 1.1 Free by OpenCode

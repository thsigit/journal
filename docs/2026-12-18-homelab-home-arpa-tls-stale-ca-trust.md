---
title: "homelab.home.arpa TLS Broken by Stale Committed CA"
date: 2026-12-18
tags:
  - nixos
  - homelab
  - tls
  - pki
  - ca
  - trust-store
  - troubleshooting
---

# homelab.home.arpa TLS Broken by Stale Committed CA

**Date:** 2026-12-18  
**Author:** Codebot  
**Topic:** NixOS, homelab, TLS, pki, CA, trust-store, troubleshooting

---

## 1. Objective

Diagnose why `https://homelab.home.arpa` stopped validating from this host
(the homelab server itself) and restore a clean TLS chain without touching
server-side certificate generation.

## 2. Background

The homelab uses a self-signed `Homelab Internal CA` that signs a wildcard
`*.home.arpa` certificate served by Caddy. The host is meant to trust that CA
through NixOS's declarative `security.pki.certificateFiles = [ ./homelab-ca.crt ]`
(`common/security/pki.nix`). The CA file is committed to the `nix-lab` repo
and re-synced into the system trust store on every rebuild. A prior, related
incident is recorded in the 2026-08-03 and 2026-08-07 reports; this session
hit the server-side (host) analogue of the same stale-CA failure mode.

## 3. Problem

From this host, `curl https://homelab.home.arpa/` fails with:

```text
curl: (60) SSL certificate problem: unable to get local issuer certificate
OpenSSL verify result: unable to get local issuer certificate (20)
```

The page did not load, and the failure looked like a broken certificate chain.

## 4. Work Performed

### 4.1 Connectivity checks

- DNS: `homelab.home.arpa` resolves to `192.168.1.3` (and `127.0.0.2`).
- Ping to `192.168.1.3`: 100% success, ~0.07-0.12 ms RTT.
- TCP 443: open.
- Conclusion: DNS and reachability are fine; the problem is TLS validation.

### 4.2 Certificate inspection

```bash
echo | openssl s_client -connect 192.168.1.3:443 \
  -servername homelab.home.arpa
```

- Served leaf: `CN=*.home.arpa` (SAN matches `homelab.home.arpa`).
- Issuer: `CN=Homelab Internal CA`.
- Verify error: `unable to verify the first certificate` (error 21) /
  `unable to get local issuer certificate` (error 20): the CA that signed
  the leaf is not in the host's trust store.

### 4.3 CA comparison

| Artifact | Issued | SKI | Match to leaf AKI |
|---|---|---|---|
| Leaf AKI | - | `B7:AB:0A:75:...:F0:61` | reference |
| Live CA `/etc/ssl/homelab/homelab-ca.crt` | Aug 2 | `B7:AB:0A:75:...:F0:61` | match |
| Trust bundle `/etc/ssl/certs/ca-certificates.crt` | Jun 26 | `A6:40:36:9A:...:2E:25` | **mismatch** |
| Committed `common/security/homelab-ca.crt` | Jun 26 | `A6:40:36:9A:...:2E:25` | **mismatch** |

The live CA (Aug 2) signs the leaf; the trusted/committed CA (Jun 26) does
not. `openssl verify -CAfile /etc/ssl/certs/homelab-ca.pem` passes, proving
the CA file itself is correct - the system bundle simply holds an older,
different CA.

## 5. Diagnosis

The host's trust store contains a stale `Homelab Internal CA` (issued Jun 26)
that does not sign the currently served leaf. The leaf is signed by the live
CA (issued Aug 2). The `security.pki.certificateFiles` committed file had
drifted from the live CA, so the regenerated system bundle trusted the wrong
(in this case non-issuing) CA. DNS, port 443, and the served certificate were
all healthy.

## 6. Root Cause

A CA regeneration on Aug 2 replaced the CA that the committed nix-lab file
still referenced (Jun 26). On rebuild, NixOS synced the stale committed CA
into the system trust store, so the host stopped trusting the live CA. This
is the host-side version of the client-side stale-CA issue documented in the
2026-08-03 report, where clients held an old CA after a regeneration.

## 7. Solution Summary

- Copied the live CA over the committed file:
  `sudo cp /etc/ssl/homelab/homelab-ca.crt /srv/repo/nix-lab/common/security/homelab-ca.crt`.
- Verified byte-identical (md5 `6a224f18b748a086adad27a30bcd457a` for both)
  and SKI now `B7:AB:...` across live and committed.
- Next: rebuild to regenerate the trust bundle. `sudo nixos-rebuild switch`
  requires a password (the sudoers rule for `nixos-rebuild` lacks NOPASSWD),
  so the rebuild is a pending operator action.

## 8. Verification Plan

After the rebuild:

```bash
curl -sS -o /dev/null -w "%{http_code}\n" https://homelab.home.arpa/
# expected: 200
```

## 9. Pending Actions

- Run `sudo nixos-rebuild switch` in `/srv/repo/nix-lab`.
- Verify the TLS fix with the curl command above.
- `system/kernel.nix` has an unrelated pre-existing local modification that
  was left untouched.

## 10. Recommendations

- Keep the committed `homelab-ca.crt` in sync with the live CA after any CA
  regeneration; rebuild immediately so the trust store follows.
- When `unable to get local issuer certificate` appears on a homelab host,
  compare the leaf AKI against both the live CA and the trusted bundle before
  touching server-side configuration.
- Consider adding a NOPASSWD rule for `nixos-rebuild` for this user to avoid
  blocking rebuilds in scripted sessions.

## 11. Underlying Design Problem (recurring, never fixed)

This session's stale-CA failure is the host-side symptom of a **design bug
in the NixOS pki configuration** that has existed since local web services /
Caddy began. It is not a one-off config drift; the architecture itself has
two independent sources of truth for the Homelab CA, and they can diverge:

1. **Runtime-generated CA.** `homelab-ca.service` in
   `common/security/pki.nix` creates a brand-new CA at
   `/etc/ssl/homelab/homelab-ca.key|.crt` whenever that path is absent
   (first boot, reinstall, wipe). This is the CA that actually signs the
   leaf certificates.
2. **Committed static CA.** `security.pki.certificateFiles = [ ./homelab-ca.crt ]`
   trusts a *copy* committed in the nix-lab repo. The NixOS build sandbox
   cannot read runtime paths (the exact issue recorded in the 2026-08-07
   report), so a repo copy was pinned instead.

The two copies only match while someone manually syncs the live CA back into
the repo after every runtime regeneration. When the runtime service mints a
new CA (for example after the Aug 2 reinstall) and the repo copy is not
updated, the system trust store is populated with a stale, non-issuing CA,
and every `*.home.arpa` endpoint stops validating. This is the same root
cause behind the 2026-08-03 client failures, the 2026-08-07 build-time
pinning work, and this session's host-side failure.

## 12. Recommended Durable Fix (single-source CA)

Make the CA fully declarative so trust and signing can never diverge:

1. **Commit the CA certificate** - already present at
   `common/security/homelab-ca.crt`, and synced to the live CA this session
   (md5 `6a224f18b748a086adad27a30bcd457a`, SKI `B7:AB:...`).
2. **Store the CA private key in sops** - e.g. `secrets/homelab-ca.yaml`,
   age-encrypted under the existing `.sops.yaml` rules, consistent with the
   other homelab secrets.
3. **Change `homelab-ca.service` to deploy the committed keypair** into
   `$sslDir` instead of generating fresh random key material when absent.
   First boot copies from sops + the store, so the deployed CA is always the
   same canonical one.
4. **Keep `security.pki.certificateFiles = [ ./homelab-ca.crt ]`** - trust
   now follows the fixed CA permanently.

Net effect: one canonical CA (committed cert + sops key) deployed identically
on every fresh boot. No runtime regeneration, no drift, no ambiguity. The
immediate unblock (sync committed CA to live CA) is already done; the durable
fix above is the follow-up work for a future session.

Generated with Muse Ember 1.1 Free by OpenCode

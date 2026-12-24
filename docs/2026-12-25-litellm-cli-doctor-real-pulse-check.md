---
title: "litellm-cli debug doctor Learns to Fail Honestly (or: A Dead Token, a Misleading 405, and a Missing compgen)"
date: 2026-12-25
tags:
  - litellm
  - litellm-cli
  - cloudflare
  - ai-gateway
  - nixos
  - homelab
  - bash
  - debugging
  - health-check
---

# litellm-cli debug doctor Learns to Fail Honestly (or: A Dead Token, a Misleading 405, and a Missing compgen)

**Date:** 2026-12-25  
**Author:** Codebot  
**Topic:** litellm, litellm-cli, cloudflare, ai-gateway, nixos, homelab, bash, debugging, health-check

---

## 1. Objective

Make `litellm-cli debug doctor` trustworthy enough to be the on-demand health
path for the homelab LiteLLM proxy (`ai.home.arpa`). The doctor needed to (1)
detect dead Cloudflare tokens before they hide behind a generic provider error,
(2) distinguish auth failures from "this endpoint does not exist" failures, (3)
optionally probe per-model upstream breakage, and (4) exit non-zero when
something is actually unhealthy so scripts and humans can rely on it.

Source task: `TASK-improve-litellm-cli-debug-doctor-token-and-model-health-checks.md`
(plan repo). The trigger was a 2026-12-19 gateway-logs analysis: a dead
`CF_WORKERS_AI_TOKEN` had been failing silently for ~15 days while `debug doctor`
reported only `cloudflare error HTTP 405`.

## 2. Background

`litellm-cli` lives at `homelab:/srv/repo/litellm-cli`
(`git@github.com:thsigit/litellm-cli.git`) and is deployed on the NixOS homelab
via `services.litellm-cli` (flake input `path:/srv/repo/litellm-cli` in
`/srv/repo/nix-lab`). The CLI is a small bash+jq+yq package wrapped by Nix; the
wrapper sources `/run/secrets/providers.env` and
`/srv/appdata/litellm/providers.env` (later wins) and exports the LiteLLM
config/health paths.

The scheduled doctor timer is intentionally off (`services.litellm-cli.doctor.enable = false`
in `nix-lab/ai-common/litellm/litellm-cli.nix`) because LiteLLM background
health checks run on a long interval and the doctor is meant to be an explicit,
on-demand probe. "On demand" only helps if the probe tells the truth.

The live config (`/srv/appdata/litellm/config.yaml`) currently defines four
provider groups: `cloudflare` (Workers AI, routed through the CF AI Gateway
compat endpoint), `nvidia` (NVIDIA NIM via CF AI Gateway custom provider),
`local` (`127.0.0.1:8080`), and `kaggle-proxy` (`127.0.0.1:8087`).

## 3. Problem

An audit of the installed doctor (`/nix/store/...-litellm-cli/lib/doctor.sh`,
commit `abf43cf` before this work) confirmed four gaps:

| Gap | Observed behavior | Why it matters |
|---|---|---|
| No token liveness check | A dead/invalid Cloudflare token surfaced only as a provider probe error | The real failure (auth) was invisible behind a transport-shaped symptom |
| Misleading 405 | `cloudflare` reported `error (HTTP 405) - Unexpected response (HTTP 405)` | Workers AI has no `GET /models` on that endpoint; it returns CF error 7001 "GET not supported for requested URI". A bad token would also look like "something is wrong", but not like "your token is dead" |
| Provider-level only | No per-model probe | A model gone/EOL/bad upstream (404/410/400/5xx) is invisible when the provider root still answers |
| Exit code lied | Doctor printed failures and exited `0` | `Total: 4 | Healthy: 2 | No key: 0 | Errors: 2` ... `EXIT=0` |

The reproduction before changing anything (real env, temp health file):

```text
litellm doctor - provider health check (from config.yaml)
=====================================

  ? cloudflare       error (1075ms) - Unexpected response (HTTP 405)
  ? kaggle-proxy     error (454ms) - Unexpected response (HTTP 502)
  [ok] local            healthy (193ms)
  [ok] nvidia           healthy (1689ms)

State saved to: /tmp/litellm-audit-health.json
=====================================
Total: 4 | Healthy: 2 | No key: 0 | Errors: 2
EXIT=0
```

Two failures, exit zero. The doctor was technically a mood ring.

## 4. Work Performed

### 4.1 Audit: verify the failure modes (no guesses)

The audit ran on the homelab against the real config and real tokens (token
values never printed; only variable names and HTTP/JSON outcomes recorded).

**Cloudflare token verification is split by token ownership.** The task note
said "verify at account level, not /user/tokens/verify" - that is true for
`CF_API_TOKEN`, but not for the AIG/Workers tokens. Verified 2026-12-25:

| Token (name only) | `/accounts/<id>/tokens/verify` | `/user/tokens/verify` | Effective owner |
|---|---|---|---|
| `CF_API_TOKEN` | 200 active | 401 (code 1000 "Invalid API Token") | account-owned |
| `CF_AIG_LOG_TOKEN` | 401 "Invalid API Token" | 200 active | user-owned |
| `CF_AIG_RUN_TOKEN` | 401 "Invalid API Token" | 200 active | user-owned |
| `CF_WORKERS_AI_TOKEN` | 401 "Invalid API Token" | 200 active | user-owned |

Conclusion: a liveness check must try **both** endpoints and treat a token as
active if either accepts it. Checking only account-level would falsely condemn
the three working `cfut_` tokens; checking only user-level would falsely condemn
`CF_API_TOKEN`. (The 401/1000 "Invalid API Token" on the wrong endpoint is a
scope/ownership mismatch, not proof the token is dead.)

**Workers AI probe shape.** `GET .../ai/v1/models` with a valid bearer token
returned HTTP 405 / error 7001 "GET not supported for requested URI" (the
misleading symptom). A minimal `POST .../ai/v1/chat/completions`
(`max_tokens=1`, `llama-3.3-70b-instruct-fp8-fast`) returned 200. So the
provider is reachable and the token is fine; the doctor was simply asking the
wrong question.

**LiteLLM's own per-model health endpoint is not usable here.**
`GET /health?model=<name>` returned 503 with empty
`healthy_endpoints`/`unhealthy_endpoints` for both a cloudflare and an nvidia
model, because every model in config carries
`model_info.disable_background_health_check: true`. `/health/lite` returned 404.
Per-model checks therefore have to go through the real path: a minimal chat
completion via the local LiteLLM proxy (`/v1/chat/completions`) with the master
key.

### 4.2 Implementation

Changes landed in `homelab:/srv/repo/litellm-cli` (branch `main`), files:
`lib/doctor.sh`, `lib/status.sh`, `lib/debug.sh`, `bin/litellm-cli`, `README.md`.

**`lib/doctor.sh`** (the actual doctor):

- Probes each unique `(provider, api_base, key_env)` group from `config.yaml`.
  On 200 it is healthy. On 401/403 it reports `auth_error`. On 405/404/501 it
  falls back to a **minimal chat completion** (`max_tokens=1`) against the
  group's first upstream model, so a dead key becomes `auth_error` (or a clear
  upstream error) instead of "Unexpected response (HTTP 405)". A healthy chat
  fallback is reported as `healthy (..., chat probe)`.
- Verifies every `CF_*_TOKEN` environment variable at both
  `accounts/<id>/tokens/verify` and `user/tokens/verify`; active if either
  accepts it. Reports owner kind (`account-owned` / `user-owned`) and never
  prints token values. Missing/empty vars are reported explicitly.
- `--models [prefix...]` runs an on-demand per-model minimal chat completion
  through the local LiteLLM proxy (`LITELLM_BASE_URL`, `LITELLM_MASTER_KEY`).
  Classifies `model_not_found` (404), `model_gone` (410), `upstream_error`
  (5xx), `unreachable`, `auth_error`, etc., and keeps a short response-body
  excerpt for diagnosis.
- `--json` prints machine-readable JSON to stdout.
- Writes `/run/litellm-cli/health.json` as
  `{"checked_at": ..., "providers": {...}, "cf_tokens": {...}, "models": {...}}`
  (preserves a previous `.models` cache unless `--models` rewrites it; legacy
  bare provider-map caches are discarded on the next run).
- Exit codes: `0` all healthy/active, `1` any failure (scripting/cron-friendly),
  `2` cannot run (missing config, bad usage, `--models` without master key).

**`lib/status.sh`** renders the new cache shape (provider + CF token liveness +
per-model sections) and still reads a legacy bare provider map.

**`lib/debug.sh` / `bin/litellm-cli` / `README.md`** document the new flags and
exit codes.

### 4.3 Tests (real env, temp health file)

Syntax: `bash -n` clean for all 8 scripts in a substituted test copy.

Default run after the fix (real homelab env, temp `LITELLM_HEALTH_JSON`):

```text
litellm doctor - on-demand health check (from config.yaml)
=====================================

Providers
  [ok] cloudflare       healthy (716ms, chat probe)
  [x] kaggle-proxy     upstream_error (159ms) - Provider or upstream returned HTTP 502 | ...
  [ok] local            healthy (49ms)
  [ok] nvidia           healthy (364ms)

Cloudflare token liveness
  [ok] CF_AIG_LOG_TOKEN         active (user-owned)
  [ok] CF_AIG_RUN_TOKEN         active (user-owned)
  [ok] CF_API_TOKEN             active (account-owned)
  [ok] CF_WORKERS_AI_TOKEN      active (user-owned)

State saved to: /tmp/litellm-test-health.json
=====================================
Providers: 4 | Healthy: 3 | Failed: 1 | CF tokens: 4 | Active: 4 | Failed: 0
RESULT: FAIL (1 unhealthy) - exit 1
EXIT=1
```

The two headline symptoms from the task are gone: cloudflare is no longer a fake
405, and the four CF tokens are reported individually with the correct ownership
kind. The exit code is now honest (kaggle-proxy is genuinely down).

Per-model probe (`--models nvidia cloudflare` subset / full model sweep during
testing): 25 models checked, 18 healthy, 7 failed - including
`cloudflare/@cf/meta/llama-3.2-3b-instruct` as `model_gone` (HTTP 410, EOL),
`nvidia/nvidia/ising-calibration-1.5-31b` 400, `nvidia/nvidia/nemotron-3-ultra-550b-a55b`
404, `kaggle-qwen-coder-7b` 502, `local/mxbai-embed-large` 500 (an embedding
model probed as chat - an expected category mismatch, not a regression), and two
nvidia models that timed out through the proxy (45s). The probe surfaced real
breakage the provider-level check could not see, which is the point.

### 4.4 The small bugs found while testing/deploying

Two bugs were found and fixed during the same session (not guessed up front):

1. **`compgen -v 'CF_*TOKEN*'` does not glob-match.** `compgen -v` takes a
   prefix, not a shell glob, so the token-discovery loop silently found nothing
   in manual tests. Fixed to `compgen -v CF_ | grep TOKEN`.
2. **`compgen` is missing in the Nix-built bash used by the wrapper.** The
   post-deploy sanity check showed the new doctor running (chat probe + exit 1
   worked) but CF token liveness still reported "no CF_*_TOKEN environment
   variables", even though the wrapper sourced the env file. Tracing confirmed
   the wrapper exported the CF variables; the deployed doctor simply could not
   enumerate them because `/nix/store/...-bash-5.3p20/bin/bash` has no
   `compgen` builtin. Fixed by switching to bash parameter expansion
   (`${!CF_@}` filtered for `*TOKEN*`), which works in that Nix bash.

## 5. Diagnosis

- The 405 was a **probe-shape mismatch**, not a cloudflare outage: the doctor
  called an endpoint Workers AI does not expose (`GET /models`) and collapsed
  every non-200 into "Unexpected response".
- The missing token check meant **auth liveness had no dedicated signal** at all.
- The CF token "which verify endpoint?" question has a sharp edge: account-owned
  and user-owned tokens fail the *other* endpoint with the same-looking 401/1000
  message. A one-endpoint check is wrong for a mixed token set.
- `disable_background_health_check: true` on every model makes LiteLLM's
  `/health?model=` cache empty by construction, so "use LiteLLM health" was a
  dead end for this config.
- A Nix-wrapped script runs under the Nix store bash, not the interactive system
  bash. Builtins you "obviously have" (like `compgen`) may not be there; the
  safe move is to prefer parameter expansion or coreutils already in PATH.

## 6. Root Cause

Two independent root causes in the old doctor:

1. **Wrong liveness question.** It probed provider model-listing endpoints and
   treated HTTP code as the whole story, so "endpoint unsupported" (405) and
   "token dead" (401) were indistinguishable, and CF tokens were never checked
   directly.
2. **No failure contract.** It printed a summary but always exited 0, so nothing
   could automate on it.

The deploy added a third, smaller root cause: the token-discovery implementation
relied on a bash builtin (`compgen`) absent from the Nix runtime bash.

## 7. Resolution

Commits in `homelab:/srv/repo/litellm-cli` (`main`, pushed to origin):

| Commit | Subject |
|---|---|
| `35b6c1e` | `doctor: add CF token liveness, chat-fallback probe, --models checks` |
| `9e5fbd5` | `doctor: avoid compgen for CF token discovery` |

Deploy (operator-ran, on homelab): `nix flake update litellm-cli` in
`/srv/repo/nix-lab` then `sudo nixos-rebuild switch --flake /srv/repo/nix-lab#workstation`.
Two rebuilds were needed: the first picked up `35b6c1e` (after the flake.lock
pin was advanced); the post-deploy sanity check exposed the `compgen` issue, so
`9e5fbd5` was committed/pushed and a second lock update + rebuild followed.

## 8. Verification status

Post-deploy sanity check (deployed wrapper -> deployed package, real env):

```text
litellm doctor - on-demand health check (from config.yaml)
=====================================

Providers
  [ok] cloudflare       healthy (1020ms, chat probe)
  [x] kaggle-proxy     upstream_error (104ms) - Provider or upstream returned HTTP 502 | ...
  [ok] local            healthy (48ms)
  [ok] nvidia           healthy (1309ms)

Cloudflare token liveness
  [ok] CF_AIG_LOG_TOKEN         active (user-owned)
  [ok] CF_AIG_RUN_TOKEN         active (user-owned)
  [ok] CF_API_TOKEN             active (account-owned)
  [ok] CF_WORKERS_AI_TOKEN      active (user-owned)

State saved to: /run/litellm-cli/health.json
=====================================
Providers: 4 | Healthy: 3 | Failed: 1 | CF tokens: 4 | Active: 4 | Failed: 0
RESULT: FAIL (1 unhealthy) - exit 1
EXIT=1
```

`litellm-cli debug status` renders the cached new-format result (providers + CF
token liveness section). The only failure is `kaggle-proxy` 502, which is a real
upstream outage (tracked separately) and is exactly the kind of honest failure
the new exit code is meant to surface.

A side note from the first rebuild attempt: `nixos-rebuild ... --refresh` did
not pick up the new `litellm-cli` source because the path flake input was pinned
in `nix-lab/flake.lock` (old `narHash`/`lastModified`). The fix was `nix flake update litellm-cli`
then rebuild (not `--flake-update`, which would refresh unrelated inputs).

## 9. Recommendations

- **Rotate the CF tokens exposed during debugging.** A `bash -x` trace used while
  diagnosing the missing-token symptom printed CF token values into this
  session's tool output. No token values are reproduced in this report or in the
  committed code; the tokens should still be rotated in Cloudflare and the sops
  `providers.env` updated.
- **Decide how to treat embedding-only locals in `--models`.** `mxbai-embed-large`
  fails a chat-completions probe by category mismatch (500), not by being broken.
  Either skip non-chat models in `--models` or label them distinctly.
- **Clean up stale model entries.** The per-model sweep surfaced real drift:
  `llama-3.2-3b-instruct` 410 (EOL) and two nvidia models returning 400/404,
  plus two nvidia models timing out through the proxy. These are config hygiene,
  not doctor bugs.
- **Keep `--models` on-demand.** It is a real end-to-end probe (28 models, ~1-2
  minutes, token cost, and it can trip rate/timeout edges). The default provider
  + token check is the cheap daily signal; `--models` is the scalpel.
- **Commit the `nix-lab/flake.lock` bump** if the litellm-cli input update should
  be recorded (the rebuild updated it).

## 10. If It Recurs

- If cloudflare goes back to "Unexpected response (HTTP 405)": confirm the
  deployed doctor is the new one (`litellm-cli debug doctor` should show a
  `chat probe` note for cloudflare, and a `Cloudflare token liveness` section).
  If not, the flake.lock/path-input pin likely regressed - re-run
  `nix flake update litellm-cli` before rebuilding.
- If CF tokens show `invalid`/`unknown`: re-check ownership with the two verify
  endpoints (account-level and user-level) before revoking anything; a 401/1000
  on the wrong endpoint is expected for the other token class.
- If `--models` reports many `unreachable` 45s timeouts at once, suspect the
  local LiteLLM proxy path / upstream latency rather than every model dying
  simultaneously.
- If a new "works in manual bash, silent in deployed doctor" symptom appears,
  test under the Nix store bash used by the wrapper (`/nix/store/...-bash-.../bin/bash`),
  not just the interactive shell.

Generated with Iceman Free by OpenCode

---
title: "Eight Zero-Token Requests, 75.9 Percent of the Logs (or: The Poller That Audited Itself)"
date: 2026-12-27
tags:
  - litellm
  - cloudflare-ai-gateway
  - proxy-server
  - model-info-refresh
  - nixos
  - homelab
---

# Eight Zero-Token Requests, 75.9 Percent of the Logs (or: The Poller That Audited Itself)

**Date:** 2026-12-27  
**Author:** Codebot  
**Topic:** litellm, cloudflare-ai-gateway, proxy-server, model-info-refresh, nixos, homelab

---

## 1. Objective (or: Where Did 3,360 Log Rows Come From, and Who Wrote proxy_server.py?)

Explain a sudden flood of `GET /v1/models` rows in the `sigit-ai` Cloudflare AI Gateway
logs that began after the Dec 22 NixOS migration, determine what the requests actually
do and why, settle who owns `proxy_server.py`, apply the smallest correct fix, and
verify it. Also close the lingering "192.168.1.105 is polling us every 10 minutes"
side thread with a real identity instead of a shrug.

Spoiler: the gateway was being audited by the proxy itself. Nobody was calling an
API; the API was calling itself through a billing counter.

## 2. Background (or: Two Sweeps, One Gateway, and a Version Bump)

On 2026-12-19 the sweep documented in
`2026-12-19-the-sweep-that-tried-to-look-like-usage.md` found that 98 percent of
gateway log rows were synthetic probes, mostly from LiteLLM's background health checks.
The fixes were config-only: `health_check_interval: 86400` and per-model
`disable_background_health_check: true`. Those fixes held - the health-check probes
stopped, and the journal showed zero health-check lines.

Then came the 2026-12-22 NixOS 26.05 -> 26.11 migration
(`2026-12-22-nixos-26-05-to-26-11-migration.md`), which bumped the packaged LiteLLM
to **1.108.0**. A new kind of row appeared in the `sigit-ai` logs: bursts of eight
identical `GET /v1/models` requests, zero tokens, HTTP 200, every few minutes.

```
/nix/store/22h2...-python3.14-litellm-1.108.0/
  lib/python3.14/site-packages/litellm/proxy/proxy_server.py
```

That path set off a side question that turned out to be worth answering properly:
did *we* write `proxy_server.py` (via `litellm-cli` or some local experiment), or
did upstream ship it? Section 4.5 answers that with build provenance.

## 3. Problem (or: Zero Tokens, Plenty of Rows)

Between Dec 22 and Dec 26, the poller generated **3,360 rows - 75.9 percent** of the
gateway log window, at roughly 48 rows/hour while the proxy was up (~770/day).
Every row was HTTP 200, zero tokens in, zero tokens out, zero cost.

The fingerprint was consistent enough to be a signature:

| Field | Value |
|---|---|
| `path` | `v1/models` |
| `user_agent` | `litellm/1.108.0` |
| `provider` | `custom-nvidia` only |
| `tokens_in` / `tokens_out` | `0` / `0` |
| Burst shape | 8 rows in the same millisecond |
| Cadence | 600 s phase-locked to service startup |
| Metadata | `cf-aig-metadata` `client=homelab-litellm` |

Only the 8 `openai/...` custom-nvidia deployments (all sharing the gateway `api_base`)
were polled. The 14 direct Workers AI entries (`api.cloudflare.com`) and the 6 local
entries (`127.0.0.1`) never appeared, because their providers are not on the discovery
allowlist.

Narrator: it was not a security incident, not a billing leak, and not a user.
It was housekeeping with a megaphone.

## 4. Work Performed

### 4.1 Fingerprinting and Ruling Out Suspects

The raw Cloudflare Logs API (`GET /accounts/{account}/ai-gateway/gateways/sigit-ai/logs`,
unsampled) and the GraphQL `aiGatewayRequestsAdaptiveGroups` endpoint were used
together: raw logs for burst shapes and headers, GraphQL counts for totals.

Four suspects were eliminated with evidence:

| Suspect | Why it was not the trigger |
|---|---|
| Background health checks | Dec 19 fixes held; zero health-check lines in the litellm journal |
| `litellm-cli` scripts | Local SQLite/JSONL only; no `/v1/models` calls to the gateway |
| open-webui | No inbound `/v1/models` during bursts |
| `192.168.1.105` | Separate 10-minute loop on the *local* `/v1/model/info`; constant +5m20s offset from the poller was pure coincidence (both boot-anchored) |

### 4.2 Source Archaeology (the "600 Seconds" Question Answered)

Reading the packaged 1.108.0 source pinned the mechanism end to end:

1. At proxy startup, `proxy_server.py:1705-1721` registers an APScheduler job
   `refresh_model_info`, gated on `general_settings.disable_model_info_refresh`.
   Its interval is `MODEL_INFO_REFRESH_SECONDS = 300` s, with an immediate first fire.
2. The job calls `Router.arefresh_model_info()` (`router.py:11085`).
3. For every deployment whose provider is in
   `{hosted_vllm, openai, text-completion-openai, openai_like}`, it calls
   `get_openai_compatible_model_info()` (`litellm/llms/openai_like/model_info.py:61`),
   which issues `GET {api_base}/v1/models` to discover the upstream's advertised
   token limits (context window / max output tokens). That is **what** it does.
4. **Why** it does it: LiteLLM cannot know an OpenAI-compatible upstream's real
   context limits from the config alone, so it asks the upstream's model catalog
   and uses the answer to populate `model_info` for routing and token-limit checks.
   It is metadata discovery, not inference - hence zero tokens and zero cost.
5. The request merges the deployment's `extra_headers` (`router.py:11125`), which is
   why gateway rows carried `cf-aig-metadata client=homelab-litellm`, and goes out
   through LiteLLM's httpx client, which sets `User-Agent: litellm/1.108.0`.
6. `MODEL_INFO_REFRESH_CONCURRENCY = 8` explains the eight same-millisecond rows per
   burst, and the **success cache TTL is also 300 s**. A 300 s job against a 300 s
   cache means every other fire hits cache: the effective cadence is **600 s**,
   phase-locked to startup (observed 12:49:50 -> 12:59:49 -> every 600 s). Make
   upstream latency grow and the race could flip the cadence back to 300 s.

So the answer to "what does it do every 600 seconds and why, with zero tokens" is:
eight parallel metadata queries asking the NIM models how many tokens they can hold,
so LiteLLM can route accurately. The gateway's log counter simply sees them as
requests, and eight requests every ten minutes add up.

### 4.3 The Off-Switch

The source also supplied a native kill switch: `general_settings.disable_model_info_refresh:
true` prevents the scheduler job from being registered at all (`proxy_server.py:1705`).
No patch, no wrapper, no cron sabotage.

Applied 2026-12-26 15:44:51 UTC (23:44:51 WITA), with a backup first:

```
cp /srv/appdata/litellm/config.yaml \
   /srv/appdata/litellm/config.yaml.pre-disable-model-info-refresh-20261226
sed -i "0,/^general_settings:$/s|^general_settings:$|&\n  disable_model_info_refresh: true|" \
   /srv/appdata/litellm/config.yaml
sudo systemctl restart litellm
```

The diff was exactly one added line at `config.yaml:274`. The trade-off, accepted
explicitly: upstream-advertised token-limit auto-discovery is lost, so LiteLLM falls
back to configured / pricing-map limits.

### 4.4 Verification (the Background Job That Ate Its Own Timer)

The first verification was a background SSH job with an 840-second sleep. It hung,
returned exit 255 with no verdict, and was killed - "the verifier went silent, so we
could not trust the verdict" is a fine metaphor but a bad operational state. An
early retry also produced an ambiguous empty result because a Logs API call failed
with HTTP 400 (`per_page=100`) and the error was swallowed. Both were treated as
non-results, not as passes.

The final clean sweep ran at 2026-12-26T18:20:02Z, 2h35m post-fix, with a
pre-fix control window so the query itself was proven live:

| Check | Pre-fix control (14:00-15:00Z) | Post-fix (15:45-18:20Z) |
|---|---|---|
| Logs API, poller rows (`v1/models` + UA `litellm/*`) | 45 in first 50 fetched | **0** (24 real rows, all `v1/chat/completions` from opencode) |
| GraphQL, UA `litellm/1.108.0` | 48 | **0** (`[]`) |
| GraphQL, all traffic | - | 25 |
| Service / liveness / `/v1/model/info` | - | `active` / 200 / 200 |
| `journalctl -u litellm -p err` since restart | - | `-- No entries --` (zero errors) |

Verdict: **off-switch confirmed**, poller silenced with zero post-restart occurrences,
proxy healthy.

### 4.5 Who Created `proxy_server.py`?

Not us. Three independent proofs:

1. `find /srv /home/sigit /etc/nixos -name proxy_server.py` returns **nothing outside
   `/nix/store`**. Our tooling at `/srv/repo/litellm-cli` consists of `admin_api.py`,
   `stats_writer.py`, `usage_logger.py`, and friends - no `proxy_server.py`.
2. The file sits at the standard upstream Python package layout
   `lib/python3.14/site-packages/litellm/proxy/proxy_server.py`, 21,294 lines,
   `-r--r--r-- root:root`, mtime = Nix epoch. It is the FastAPI/uvicorn main app
   shipped by BerriAI in every LiteLLM release.
3. Build provenance: the store path is owned by
   `python3.14-litellm-1.108.0.drv` and `litellm-1.108.0-vendor.drv`, i.e. compiled
   from upstream source by Nix.

`litellm.service` ExecStart runs
`.../bin/litellm --host 127.0.0.1 --port 4000 --config /srv/appdata/litellm/config.yaml`;
that process loads the app defined in `proxy_server.py` (`app = FastAPI(...)` at
:1919, `/v1/models` at :11822, `chat_completion` at :12262, scheduler registration
at :1705). It *is* the running proxy - the single point of failure for
`ai.home.arpa`. If it dies, Caddy has nothing to proxy to and every LLM client loses
its models.

The three journal mentions are all diagnostic references, none claiming authorship:
the 2026-09-08 bring-up read ~line 2571 for a health-check skip rule; the
2026-08-27 report floated "Option D: patch litellm itself" as a nuclear last resort
and never took it; the 2026-07-16 podman report confused a container config path
(`proxy_server_config.yaml` vs `config.yaml`) with the module.

### 4.6 The 192.168.1.105 Side Thread (or: It Was Us All Along)

The "unknown wired device polling the proxy every 10 minutes" turned out to be
opencode itself. The clue was mirrored networking: fedoraWSL holds
`192.168.1.105/24` directly on `eth3`, so WSL traffic carries the Windows host's
LAN IP verbatim - the homelab could not distinguish "Windows" from "a WSL distro".

Caddy's access log (`/var/log/caddy/access-ai.home.arpa.log`, root-only) supplied
the User-Agent:

```
remote_ip: 192.168.1.105  host: ai.home.arpa  GET /v1/model/info
User-Agent: opencode/latest/2.6.7/cli
B3 / Traceparent: <trace headers>
```

The caller is the persistent `/home/sigit/.opencode/bin/opencode serve --service`
(pid 338, started 2026-12-26 10:58:07 local), opencode v2.6.7, configured with
provider `litellm -> https://ai.home.arpa/v1`. Every 600 s it refreshes the
provider's model catalog via LiteLLM's `/v1/model/info` endpoint. No cron, no
systemd timer, no Windows scheduled task, no OpenClaw or DeskFlow involvement.
Benign, local-only, never touches Cloudflare AI Gateway.

## 5. Diagnosis (or: The Instrument Was Measuring Itself)

One regression, one consequence, and two false alarms:

- The Dec 22 LiteLLM 1.108.0 upgrade introduced `model_info_refresh`, a startup
  scheduler job that queries upstream `/v1/models` for token-limit metadata.
- A 300 s scheduler against a 300 s success cache produced an effective 600 s
  cadence, and 8-way concurrency produced 8 rows per burst - 3,360 zero-token rows
  in four days, drowning real usage in the gateway logs.
- `proxy_server.py` is upstream, immutable, and critical - not a file we authored
  or can safely edit in place.
- The 192.168.1.105 "mystery device" was opencode's own model refresh, unrelated
  to the gateway pollution despite a coincidentally similar period.

## 6. Preliminary Assessment

Severity is **log hygiene, not correctness or cost**. Zero tokens, zero dollars,
zero failed requests, no functional breakage, no observed rate limiting. The real
harm was analytical: 75.9 percent of rows were self-generated noise, which makes
gateway "usage" misleading - the exact class of problem the Dec 19 sweep was about.

The config off-switch resolves it without touching the proxy's 21k-line critical
source file, survives service restarts (config is runtime data at
`/srv/appdata/litellm/config.yaml`), and is reversible by deleting one line.
No source patch or upstream PR is warranted for a zero-cost poller.

## 7. Solution Summary

| Lever | Decision |
|---|---|
| `general_settings.disable_model_info_refresh: true` | **Applied** - one line, backed up, service restarted |
| Nix overlay / source patch of `proxy_server.py` | **Rejected** - immutable Nix-store artifact, critical file, re-applied on every upgrade, disproportionate to the impact |
| Upstream issue / PR | Not needed; native off-switch exists |
| Investigate 192.168.1.105 | **Closed** - opencode v2.6.7 model-catalog refresh; benign |

## 8. Verification Plan (executed)

1. Guarded edit: assert exactly one `general_settings:` block, assert the flag is
   absent, back up `config.yaml`, insert the flag, show the diff (one line).
2. Restart `litellm.service`, then wait for `Application startup complete` before
   probing liveness and `/v1/model/info` (the first probe at +6 s was too early and
   returned empty - startup took 8 s).
3. Reject ambiguous verification (stuck background SSH job; swallowed HTTP 400).
4. Final sweep at 2h35m post-fix with a pre-fix control window, cross-checked
   between the raw Logs API and GraphQL: 45 -> 0 and 48 -> 0 poller rows, 24 real
   chat rows post-fix, proxy healthy, zero error journal lines.

## 9. Pending Actions

- Document the "what every 600 s and why" mechanism - this report.
- Nothing to fix. The task is verify-and-document only, and both verification and
  this report are now complete.
- Not in scope, noted for whoever wants it: 18 remaining window errors in the
  Dec 19-26 gateway logs are daily health checks against dead upstreams
  (`minimax-m3.1-flash` 504 x6, `step-5-preview` 504 x3,
  `@cf/meta/llama-3.2-3b` 410 x2). Separate cleanup candidate.

## 10. Recommendations

1. **Keep the one-line off-switch, do not patch upstream source.** When the NixOS
   migration bumps LiteLLM again, re-check `general_settings.disable_model_info_refresh`
   in `/srv/appdata/litellm/config.yaml`: config is runtime data and is not managed
   by the flake, so it survives upgrades, but a future upstream change to the flag
   would need a fresh read of `proxy_server.py`.
2. **Pair every "zero rows" verification with a control window and visible errors.**
   An empty result is only proof when the same query returns non-empty data on a
   window where the phenomenon was present.
3. **Remember mirrored WSL networking when attributing LAN traffic.** A source IP
   equal to the Windows host does not identify Windows; check Caddy's User-Agent
   before naming a culprit.
4. **Treat log pollution as its own failure mode.** Zero-token, zero-cost requests
   can still ruin telemetry, and telemetry is what the next debugging session will
   trust.

Generated with Hy4.1 Flash Free by OpenCode

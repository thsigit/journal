---
title: "The Sweep That Tried to Look Like Usage: 98 Percent Robots"
date: 2026-12-19
tags:
  - litellm
  - cloudflare-ai-gateway
  - cloudflare-workers-ai
  - health-checks
  - homelab
---

# The Sweep That Tried to Look Like Usage: 98 Percent Robots

**Date:** 2026-12-19  
**Author:** Codebot  
**Topic:** litellm, cloudflare-ai-gateway, cloudflare-workers-ai, health-checks, homelab

---

## 1. Objective (or: 99,000 Logs, and Almost None of Them Were You)

Close the pending task `TASK-cf-gateway-logs-read-2026-11-28` ("pull two
weeks of `sigit-ai` gateway logs, summarize by provider/model/status,
hunt errors and 410s, decide on Logpush and on `cf-aig-metadata`
attribution, validate cache behaviour in production"), and fix whatever
the logs turned out to be hiding. The work ran in two sessions on the
same day: a forked analysis session that pulled and dissected the logs,
and the main session that executed the repairs. This report covers both,
because the repairs changed the thing being measured mid-measurement -
which, it turns out, is also the story.

Headline results, up front: the gateway held 99,000 logs and 98.0% of the
last two weeks were LiteLLM's own background health-check probes talking
to itself. Buried under them were two NVIDIA models breaking upstream in
mid-December and a Workers AI token that had been dead for 15 days,
invisibly, because Cloudflare does not log authentication failures at the
edge. All three are fixed. The logs are now quiet enough to mean
something again.

## 2. Background (or: Two Roads into One Gateway)

Traffic reaches the `sigit-ai` Cloudflare AI Gateway by two paths:

| Path | Route | Gateway `user_agent` | Recorded where |
|---|---|---|---|
| via LiteLLM | clients -> `ai.home.arpa` (LiteLLM :4000) -> gateway `custom-nvidia` / Workers AI | `AsyncOpenAI/Python 2.33.0` | LiteLLM usage log + gateway log |
| direct | opencode `cloudflare-ai-gateway` provider -> gateway `custom-nvidia` | `opencode/latest/<version>/cli`, tagged `cf.session_id` | gateway log only |

The second path matters for everything that follows: direct calls bypass
LiteLLM entirely, so the gateway log is their *only* record. LiteLLM on
the homelab runs as a native systemd service reading
`/srv/appdata/litellm/config.yaml` directly (an early recon finding worth
stating plainly: the installed `litellm-cli` has no `providers`
blacklist/render commands and there is no providers.json/render pipeline
on the live system, whatever older skill text claimed - the main session
patched that stale skill text the same day). Editing the config means
editing that file and restarting `litellm.service`; the config is read
once at startup.

Gateway facts at probe time: `collect_logs=true`, `cache_ttl=86400`,
gateway created 2026-11-11, oldest stored log
2026-11-14T07:08:13.704Z (the cutover day), `total_count` 99,000.
Created after the 2026-09-24 legacy cutoff, so the legacy 100,000-log
account cap narrative does not apply; observed retention was at least
35 days, whatever the Workers Logs default says on paper.

## 3. Problem (or: The Haystack Was Mostly Other Haystack)

Four things were wrong, in ascending order of nastiness:

1. **The logs did not describe usage.** Last-14-days pull: 18,122 logs
   filtered, 18,055 fetched (67 same-millisecond cursor-boundary rows
   missed, 0.4%). Of those, 17,690 (98.0%) carried the LiteLLM outbound
   UA. Real direct traffic was 266 OpenCode calls plus 99 curl tests.
   Eight models accounted for 99.7% of the window at ~2,200 calls each -
   the signature of a sweep, not of anyone's afternoon.
2. **Models were dying upstream and nobody could see it clearly.** 88.5%
   of the sweep's failures clustered in three NVIDIA models that broke
   on specific December dates (section 4.2).
3. **Workers AI had been dead since 2026-12-04 17:43Z.** `@cf/*` models
   via LiteLLM returned 401 from Cloudflare, and - the nasty part - a
   failed-auth call at the CF edge creates *no gateway log at all*. The
   provider did not error noisily; it simply stopped existing in the
   logs. 43,337 historical `workers-ai` rows, then silence.
4. **The homelab kept dropping off the network mid-work.** The first
   full pull died at page 100 of ~362 when SSH hung on a dead route.
   Journal showed ~28 boots Dec 8-19. Whether that was instability or
   deliberate reboots was itself a diagnosis (section 4.6).

## 4. Work Performed

### 4.1 Pulling two weeks (or: 362 Pages, One Network Drop)

Logs API cursor pull (`per_page=50`, `created_at` cursor, aggregates
only - request/response payloads were deliberately not exported):

```text
window: 2026-12-05T04:34:46Z -> 2026-12-19T04:34:46Z
filtered total_count: 18122   fetched: 18055   pages: 362   elapsed: 220s
```

The first attempt died at page 100 (5,000 rows, 61s) when the homelab
link dropped - an early, unwanted preview of section 4.6. The rerun
completed. Server-side `total_count` slices (deprecated
provider/model/status/date filters, one request per slice) did the
dating work afterwards without re-pulling rows.

Window shape:

| Provider | Rows |
|---|---|
| `custom-nvidia` | 18,055 (100%) |
| `workers-ai` | 0 (last entry 2026-12-04T17:43:25Z) |

| User agent | Rows | Share |
|---|---|---|
| `AsyncOpenAI/Python 2.33.0` (LiteLLM) | 17,690 | 98.0% |
| `opencode/latest/2.6.4/cli` + `2.4.6/cli` | 266 | 1.5% |
| `curl/8.18.0` | 99 | 0.5% |

Tokens: in 24,734,345, out 53,959 (avg out 3.0/req - probe-shaped, not
chat-shaped). Gateway `cost` was 0 on every row (`custom_cost=false`,
BYOK): CF is not the billing record here. Duration: p50 834ms, p95
2,264ms, p99 6,239ms, max 741,146ms - the tail is error timeouts, not
cold starts. No cold-start signature was found anywhere in the window.

### 4.2 Error anatomy (or: Three Models, Three Funerals)

Status totals: 200 x16,515 (91.5%); failures 1,540 (8.5%) - 410 x654,
400 x602, 404 x210, 504 x44, 520 x27, 503 x3. Dated by slice:

| Model | Failure | Onset | Evidence |
|---|---|---|---|
| `mistralai/mistral-large-4-1t-a52b` | 410 | ~Dec 16 (0 failures Dec 5-14; 656 in Dec 16-19) | every sweep, ~187/day |
| `nvidia/nemotron-3.5-bolt-e4b` | 400 (+520 @ ~741s) | ~Dec 14 (367 in Dec 14-16) | most sweeps, then partial |
| `nvidia/ising-calibration-1.5-31b` | 404 | ~Dec 16 (190 in Dec 16-19) | ~1/3 of sweeps |

Failures are never cached (verified: `cached=true AND success=false`
count = 0), so the sweep re-hammered dead endpoints every cycle. The
headline cache figure - 88.6% `cached=true` - is a probe artifact:
identical health-check requests hitting a 86400s TTL. Real OpenCode
calls in the newest-50 sample were 0% cached, tokens_in averaging
~138k. Cache validation (task goal 4) therefore reads: TTL configured
and effective for repeated identical requests; irrelevant to real
unique-prompt traffic.

Per-day volume (749-2,038, with **zero on Dec 12** and 168 on Dec 13)
tracked homelab uptime, not demand - see 4.6.

### 4.3 The Workers AI token (or: Dead Since Dec 4, Silent the Whole Time)

Fork-session live test, before any repair: an `@cf/*` chat call via
LiteLLM returned Cloudflare 401 (`code 10000`), account-level
`tokens/verify` rejected `CF_WORKERS_AI_TOKEN` as invalid, and the
failed call produced no new gateway log. Diagnosis: token dead since
the last successful log at 2026-12-04T17:43:25Z.

Main-session repair: the operator replaced the token in the SOPS source
(Dec 19, 13:46 WITA); the live `/run/secrets` env was stale from the
10:27 boot (hashes differed). The first install attempt aborted safely
because the verification gate used account-token verify, which rejects
this token type - the gate was corrected (a direct Workers AI inference
200 from the 53-char Workers-AI-scoped token), the decrypted env was
installed live, LiteLLM restarted. Verified: `@cf/*` via LiteLLM -> 200,
first `workers-ai` gateway logs since Dec 4 at 05:48Z. Durable (SOPS
source matches live); the temporary backup was shredded. Earlier recon
note that still stands: `CF_API_TOKEN` is healthy/active but cannot mint
tokens (9109), so token *replacement* remains a dashboard action by the
operator.

### 4.4 Dead models (or: One Gone, One Hanging, One Fine)

Direct upstream probes (initially 403/1010ed under a python-urllib UA,
clean under curl - bot-filtering is also a diagnostic variable):

- **`mistral-large-4-1t-a52b`**: absent from NVIDIA's 33-model catalog;
  direct probe 410, end-of-life 2026-12-15T09:00:00Z. Removed from the
  LiteLLM config. (The same model was stubbed in the opencode gateway
  picker the same day - see the sibling report
  `2026-12-19-every-listed-model-actually-works.md`; two layers, two
  removals, both needed.)
- **`ising-calibration-1.5-31b`**: in catalog, direct 200. Kept. Its
  intermittent LiteLLM-path 404s/200s are upstream weather, not death.
- **`nemotron-3.5-bolt-e4b`**: in catalog but hangs >90s direct - the
  same hang behind its 741s gateway timeouts. Initially kept with
  health checks off; removed later on operator instruction (backup
  retained, restart verified: bolt and mistral absent from
  `/v1/models`, laguna answering 200).

### 4.5 Killing the sweep, twice (or: Belt, Braces, and a Second Belt)

The sweep's source, verified in LiteLLM 1.86.0 source and live config:
`general_settings.background_health_checks: true` with default interval
300s; per-deployment opt-out exists as
`model_info.disable_background_health_check`. Two independent fixes
landed the same day and now coexist in the live config (verified at
report time: `health_check_interval: 86400` present at line 254, the
disable flag on 27 entries in total, `mistral`/`bolt` at zero config
references, ising present):

1. **Main session - per-model disable.** Backup
   `config.yaml.bak-20261219-pre-gateway-fixes` taken first. Two failed
   attempts, both safe: system python had no yaml (aborted pre-write);
   a flag placed under `litellm_params` was forwarded upstream and 400'd
   (LiteLLM forwards unknown params; placement is load-bearing). Final:
   `disable_background_health_check: true` under `model_info:` on all 23
   gateway entries (NVIDIA + Workers AI), validated (29 models, 0
   misplaced flags), installed, restarted, laguna 200. Silence verified
   in gateway logs: sweeps at 04:56:23 / 05:02:23 / 05:08:23Z present,
   the expected 05:14:23 burst absent when checked at 05:18:22Z.
   `local/*` deployments kept their pre-existing disable flags.
2. **Fork session - interval.** On operator choice between pure
   on-demand (`background_health_checks: false`) and a long interval,
   the operator picked the interval: `health_check_interval: 86400`
   inserted under `general_settings` (backup
   `config.yaml.bak-20261219T141226-pre-health-interval`), service
   restarted 14:12:44 WITA, startup complete, `/health` answering 200
   via Caddy. Rationale recorded at the time: the ai.home.arpa homepage
   fetches `/health` on load with a 5s abort timeout, so pure on-demand
   live probing would mostly render `health: n/a`; the interval mode
   keeps `/health` instant from cache while cutting the sweep to once a
   day. With the per-model disables also in place, gateway-group models
   are not probed by either mechanism.

On-demand paths that remain, both verified working: `curl
https://ai.home.arpa/health` (Caddy injects the master key server-side
for its `@readonly` matcher, which already includes `/health`), with
`?model=<model_name>` for a single model; and `litellm-cli debug doctor`
(provider-level live probe writing `/run/litellm-cli/health.json`, read
back by `debug status`). Improving doctor is now a tracked task
(section 9) - its current output already proved diagnostic on the day:
`cloudflare error (HTTP 405)` underneath a real 401 story.

### 4.6 Reboot churn (or: 28 Boots, Zero Panics)

The fork session counted ~28 boots Dec 8-19 with many sub-2-hour boots
and a 31-hour Dec 12-13 hole exactly matching the zero-log day. The
main session's journal verdict: previous boots end in clean logind
shutdowns ("The system will reboot now!"), with zero kernel thermal,
MCE, OOM, or panic errors. Dec 12 was a deliberate power-off (operator
confirmed), and the same day's SSH drops were the 10:22/10:27 WITA
reboot pair - deliberate reboots/power-offs throughout, not hardware
instability. Conclusion: nothing to fix; the churn (including
rebuild-test clusters) is operator behaviour, and it, not demand,
drives day-to-day gateway volume variance.

### 4.7 cf-aig-metadata and Logpush (or: The Two Decisions That Stay Decisions)

Task goals 2 and 3, decided against implementation, with reasons
recorded in the closed task file:

- **Logpush: deferred.** The Logs API pull works at this volume
  (~18k/14d, now far less post-sweep), CF retained everything since
  2026-11-14, and Logpush would mean an encrypted-body export (bodies
  exported even with payload collection off), RSA key management,
  external storage, and per-volume billing. Revisit triggers: retention
  starts rolling the oldest log forward, volume grows by an order of
  magnitude, or an audit/archive need appears. Destination if adopted:
  R2 via Basin Pipelines, AI Gateway dataset.
- **`cf-aig-metadata`: not required.** Single tenant; only metadata in
  the window was `cf.session_id` on the 266 direct OpenCode calls, and
  `user_agent` already separates the paths. The injection point if ever
  needed is a static JSON header in LiteLLM `extra_headers` on the
  gateway groups. CF-side per-user analytics (User Insights / GraphQL
  `metadataValue` grouping) was tested and is unreachable with current
  tokens - an Account Analytics Read token would be a new issuance,
  tracked as an optional follow-up, not a need.

## 5. Diagnosis (or: The Instrument Was Measuring Itself)

1. **Background health checks at a 300s default turned the gateway log
   into a self-portrait.** 98.0% of rows were probes; every derived
   metric (cache hit rate 88.6%, tokens_in 24.7M, error rate 8.5%) was
   primarily a statement about the probe loop, not about usage. Any
   analysis that does not segment by path/UA first is analysing the
   instrument. The fix is boring: don't probe what you don't act on -
   the results were not alerting anyone to the mistral/bolt/ising
   breakages; a human reading logs was.
2. **Auth failures at the CF edge are invisible in gateway logs.** That
   single blind spot hid a dead Workers AI path for 15 days. Gateway
   silence for a provider is evidence of *nothing* until a live call
   says otherwise.
3. **Placement is semantics.** The same disable flag under
   `litellm_params` (forwarded upstream, 400) vs `model_info` (honoured
   locally, sweep off) is the difference between an outage and a fix.
   Validate structure, not intention - 29 models / 0 misplaced is the
   kind of sentence that should accompany any future config surgery.
4. **Several recon assumptions were stale** (litellm-cli subcommands,
   render pipeline, token verify endpoint behaviour for account-owned
   tokens, python-urllib UA blocked by CF 403/1010). Each was caught by
   running the thing rather than trusting the document - including this
   report's own first pull, killed by the very reboot churn under
   investigation.
5. **Boots are not instability until the journal says so.** Clean
   logind shutdown lines and an operator-confirmed power-off explained
   a fortnight of "concerning" boot counts. Count first, conclude after
   reading the ends of the boots.

## 6. Preliminary Assessment

| Item | Before (2026-12-19 morning) | After (verified) |
|---|---|---|
| Workers AI via LiteLLM | 401 since Dec 4 17:43Z, no gateway logs | 200; gateway logs resumed 05:48Z |
| `mistral-large-4-1t-a52b` | probed every ~6 min, 410 since ~Dec 16 | removed from LiteLLM config (absent from `/v1/models`) |
| `nemotron-3.5-bolt-e4b` | 400s + 741s timeouts since ~Dec 14 | removed on instruction (absent from `/v1/models`) |
| `ising-calibration-1.5-31b` | intermittent 404 | kept - direct 200, upstream weather |
| Background sweep | every 300s, 23 gateway models, ~1,300-2,000 logs/day | per-model disabled (gateway groups) + interval 86400 |
| Gateway log volume | 99,000 total, 98% probes | expected: real calls only (verify on next pull) |
| Homelab boots | feared unstable | deliberate reboots/power-offs, clean shutdowns |

## 7. Solution Summary

No single change fixed this; a stack did, each layer verified live
before the next was trusted: token replaced in SOPS and installed to
the live env with a corrected verification gate; dead/hanging models
removed after direct upstream probes (catalog membership + live
round-trip, not gateway-log vibes); sweep neutralised twice over
(per-model `model_info` disables from the main session, 86400s interval
from the fork session, both present in the live config); stale skill
documentation patched in the same pass. Rollbacks retained:
`config.yaml.bak-20261219-pre-gateway-fixes`,
`config.yaml.bak-20261219-pre-bolt-remove`,
`config.yaml.bak-20261219T141226-pre-health-interval` (restore file +
`systemctl restart litellm`).

## 8. Verification Plan (executed)

```bash
# fork session - the pull
# cf_agg2.py on homelab: 362 cursor pages, 18,055 rows, aggregates only
# cf_slices.py: per-model failure buckets, cached-failures = 0,
#   workers-ai per-day counts (Dec 2: 728, Dec 3: 1989, Dec 4: 923, Dec 5: 0)
# live @cf test call via LiteLLM -> 401 pre-fix (fork), -> 200 post-fix (main)

# main session - repairs
# direct Workers AI inference 200 (corrected gate) before install
# @cf/* via LiteLLM 200 after install; first workers-ai gateway logs 05:48Z
# mistral: absent from NVIDIA catalog (33), direct 410 EOL 2026-12-15T09:00:00Z
# bolt/mistral absent from /v1/models after removal; laguna 200
# sweep silence: 05:14:23Z burst absent when checked 05:18:22Z

# fork session - interval change
grep -n -A4 "^general_settings:" /srv/appdata/litellm/config.yaml
#   background_health_checks: true / health_check_interval: 86400
systemctl is-active litellm.service   # active after restart 14:12:44 WITA
curl -sk https://ai.home.arpa/health  # HTTP 200 via Caddy readonly injection
# live config at report time: disable flags present, mistral=0, bolt=0, ising present

# reboot verdict (main session journal)
journalctl --list-boots   # clean logind shutdowns; zero thermal/MCE/OOM/panic
```

One honest gap: the fork session's post-restart cadence probe showed
zero AsyncOpenAI rows newer than restart+60s at first check; the
decisive second observation belongs to the main session's sweep-absence
check above, which was clean. A fresh one-week pull after the fix is
the remaining numeric confirmation (section 9).

## 9. Pending Actions

- **Verify the volume drop:** one-week Logs API count pull in ~7 days -
  expect gateway rows to be real calls only (direct + LiteLLM-routed),
  and no 410/400 clusters. Count slices suffice; no full pull needed.
- **New task created:** improve `litellm-cli debug doctor` - CF token
  liveness via account-level verify (values never printed), auth-vs-405
  error distinction, optional per-model `/health?model=` checks,
  scripting exit codes. Doctor is now the on-demand path, so it should
  be trustworthy.
- **New task created:** optional CF follow-ups, each a decide-or-do -
  Account Analytics Read token for GraphQL trends; static
  `cf-aig-metadata` injection via LiteLLM `extra_headers`;
  direct-vs-LiteLLM path consolidation decision; dead
  `kaggle-qwen-coder-7b` deployment keep/remove.
- **Explicitly deferred by the operator:** a weekly count-only sentinel
  script (failures by model, workers-ai volume, newest-log age). Not
  now; the interval fix plus doctor-on-demand covers the need.
- Closed this session: `TASK-cf-gateway-logs-read-2026-11-28` archived
  2026-12-19 with the full numeric record in its Notes.

## 10. Recommendations

1. **Segment before you summarize.** Split gateway logs by path/UA
   before computing any rate. 88.6% cache hits and 24.7M tokens-in were
   statements about a health-check loop; the real-traffic numbers
   (266 direct calls, ~138k tokens_in each, 0% cached) were hiding in
   the same table.
2. **Probes should be on-demand or rare, and they should be yours.**
   A 300s default sweep across 23 gateway models produced ~1,300-2,000
   logs/day and alerted on nothing. Interval 86400 plus per-model
   disables for cosmetic-only groups is the right shape; `curl
   ai.home.arpa/health?model=...` and `litellm-cli debug doctor` are
   the demand side.
3. **Treat provider silence as a question, not an answer.** Auth
   failures create no gateway log. Pair absence-in-logs with one live
   call and a token verify before concluding anything - that pair of
   checks is what turned "workers-ai stopped Dec 4" from a mystery into
   a one-line diagnosis.
4. **Date breakages with slices, not pulls.** `total_count` per
   model/status/day-bucket localized three upstream deaths to specific
   December dates for ~15 requests. Full pulls are for distributions
   (latency, tokens, UA mix); counts are CF-side aggregation and should
   be the default tool.
5. **Placement and gates are part of the fix.** Flag under the wrong
   key = forwarded upstream = 400. Verification gate using the wrong
   verify endpoint = good token rejected. In both cases the safe
   failure (abort before writing, shredded temp backup) came from
   checking structure and refunding assumptions, not from confidence.
6. **Read the ends of the boots before fearing the count.** 28 boots
   looked like dying hardware; the journals said clean shutdowns and
   an operator with a power button. Evidence first, remediation second -
   in that order, or not at all.

Generated with Muse Ember 1.1 Free by OpenCode

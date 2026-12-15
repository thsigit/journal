---
title: "Three Skills for the Free Model Shelf"
date: 2026-12-16
tags:
  - opencode
  - skills
  - cloudflare
  - ai-gateway
  - nvidia-nim
  - workers-ai
  - model-pruning
  - free-models
---

# Three Skills for the Free Model Shelf

**Date:** 2026-12-16  
**Author:** Codebot  
**Topic:** opencode, skills, cloudflare-ai-gateway, nvidia-nim, workers-ai, model-pruning, free-models

---

## 1. Objective (or: What Does "Free" Actually Mean at 2 A.M.?)

Between 2026-12-09 and 2026-12-16, three OpenCode skills were created or
updated around one question: which free models actually answer, and how do we
make the model list say so honestly?

1. Create `prune-cloudflare-ai-gateway-models` - a prune skill for the
   `cloudflare-ai-gateway` provider (the `custom-nvidia` upstream), which had
   no prune skill and did not respond to the whitelist mechanism the other
   prune skills rely on.
2. Extend that skill with a **direct NVIDIA NIM cross-check** and **discovery
   additions**: test gateway failures direct on NIM to label the root cause,
   and add working NIM text models that are not yet in `opencode.json`.
3. Update `prune-cloudflare-models` (Cloudflare Workers AI) after its listing
   kept showing deprecated models the whitelist had already excluded.
4. Create `check-opencode-free-models` - a read-only skill that lists only the
   built-in `opencode/*` free models still available, for use whenever
   `Free usage limit reached` appears.

One policy decision frames all of it, confirmed by the operator mid-session:
**all NVIDIA models used by OpenCode are routed via the Cloudflare AI Gateway.**
Direct NIM is a diagnostic and discovery route only; a model counts as usable
when it works through the gateway, because that is the route OpenCode calls.

## 2. Background (or: A Catalog Full of Models, Half of Them Ghosts)

The prune family predates this session. `prune-nvidia-models`,
`prune-kenari-models`, `prune-openrouter-models`, and `prune-cloudflare-models`
share one mechanism: live-test text models with chat round-trips, then write a
provider `whitelist` of only the PASS models. For those providers the
whitelist gates what `opencode models` lists.

Two gaps were already visible before this session:

- The `cloudflare-ai-gateway` provider had no prune skill at all. Its catalog
  (about 95 built-in ids) could not be pruned by whitelist, blacklist, or
  `disabled`, a fact recorded in the 2026-11-27 catalog report. What worked
  there was a per-model stub: `{"status": "deprecated"}`.
- opencode.json is a per-host file. Every prune lands on one host; a fleet
  prune means re-running per host over the SSH mesh.

The 2026-12-09 session pruned this host's gateway catalog (11 working models
restored/kept), Workers AI (13), Kenari (7), and OpenRouter (8) by whitelist,
removed the now-duplicate `cloudflare-workers-ai` provider, and left the
inactive Kaggle proxy untouched. This report covers the skills that came out
of the follow-up work around those prunes, not the prunes themselves.

## 3. Problem (or: Three Ways a Model List Lies to You)

**Wall 1 - listing mechanisms differ per provider.** Whitelist gates the
built-in catalog for some providers, gateway catalog entries ignore it, and
explicit `models` entries list regardless of whitelist. A script can report
success while `opencode models` still shows dead models. (Workers AI proved
this on 2026-12-16; see section 4.3.)

**Wall 2 - reasoning models look dead.** Reasoning models emit into
`reasoning_content` first. With a tiny `max_tokens` they return empty
`content` plus `finish_reason: "length"` and fail a naive content-only test.
The first gateway test of this session used `max_tokens` 10 and content-only
checking; 7 of 10 active models were wrongly marked EMPTY, deprecated stubs
were written for them, and the `plan` agent's model
(`nvidia/nemotron-3-ultra-550b-a55b`) plus the global default
(`nvidia/nemotron-3.5-lightning-30b-a3b`) disappeared from the listing. The
operator noticed before anything else did, which is the correct order of
operations, however embarrassing for the automation.

**Wall 3 - a failure through the gateway has two possible homes.** When a
model fails via `custom-nvidia`, is the gateway route broken, or is the
NVIDIA function itself down? The error strings alone (`503` JetStream,
`400 DEGRADED`, timeouts) do not say. The direct NIM route answers it, because
both doors reach the same backend functions.

## 4. Work Performed

### 4.1 New skill: `prune-cloudflare-ai-gateway-models` (2026-12-09)

Created `~/.config/opencode/skills/prune-cloudflare-ai-gateway-models/` with
`SKILL.md` and `prune-cloudflare-ai-gateway-models.sh`, cloned from
`prune-nvidia-models` and adapted for the gateway route. The deltas:

- **Auth.** The gateway Run token (`cfut_...`), read from the active
  `cloudflare-ai-gateway` credential in `opencode auth export` (or
  `~/.secrets/cf-aig-run-token`). Not the NVIDIA key, and not the narrow
  Cloudflare API token (`cfat_...`), which the gateway rejects with
  `401 / 2009 Unauthorized`.
- **Endpoint.** `baseURL` from
  `provider.cloudflare-ai-gateway.options.baseURL` (the `custom-nvidia`
  upstream), with the live catalog fetched from `{baseURL}/models` - about
  33 models with metadata, falling back to the config registry if the fetch
  fails.
- **Reasoning-aware PASS test (the Wall 2 fix).** `max_tokens` 256 by default;
  PASS if `content` **or** `reasoning_content` is non-empty, or a
  `finish_reason` is present. Handles both the standard OpenAI shape and the
  gateway-wrapped `{success, result, error}` shape.
- **Stub-based `--apply`.** In OpenCode v2.4.6, whitelist/blacklist/disabled
  do not hide gateway catalog entries. `--apply` writes
  `{"name": <id>, "status": "deprecated"}` for every unwanted id and removes
  `status` from PASS models. The `name` field is load-bearing: `status` alone
  was silently ignored and the entry kept listing (found with four dead
  catalog-leak ids that 404/410 on `custom-nvidia`; adding `name` hid them).
  Backups are written as `opencode.json.pre-prune-<timestamp>` before apply.

Verification on 2026-12-09: full live-catalog test gave 12 PASS of 17 text
models (the reasoning models now correctly PASS, including the two the first
flawed test had killed), and the stub logic was dry-run against a copy of the
config: 12 active, everything else stubbed, names preserved. The live config
was deliberately left as-is at that point; the 11-model working set from the
manual fix stayed.

### 4.2 Direct NIM cross-check and discovery additions (2026-12-15)

The gateway test on 2026-12-15 covered the 12 then-listed gateway models:
6 PASS, `mistralai/mistral-large-4-1t-a52b` EOL-410, `openai/gpt-6.3-astra`
404, plus a degraded group - `nemotron-3-ultra-550b` (`503` no JetStream ack),
`nemotron-3.5-bolt-e4b` (`400` DEGRADED function), `kimi-k3.1-pro` and
`ising-calibration-1.5-31b` (timeouts). A retest reproduced every failure
identically.

Two targeted stubs went in first, for the definitively gone only:
`mistralai/mistral-large-4-1t-a52b` (EOL-410) and `openai/gpt-6.3-astra`
(a built-in catalog leak - an OpenAI-route id that `custom-nvidia` has never
served). Both disappeared from `opencode models`; 10 gateway models remained.

Then the cross-check was built into the skill (delta 4):

- Any model that fails via the gateway is re-tested direct against
  `https://integrate.api.nvidia.com/v1`, using the NVIDIA key from
  `~/.secrets/nvidia-key` (or `NVIDIA_API_KEY`), read programmatically inside
  python and never printed or passed on a command line. Missing key skips the
  cross-check with a warning; `--no-direct-nim` disables it.
- The live NIM catalog (33 ids) is fetched once. Failing ids absent from it
  are labeled `NOT-IN-NIM-CATALOG` (gateway-private or leak; no direct route).
- Root-cause labels: direct PASS + gateway FAIL = gateway route problem;
  FAIL on both with same/similar errors = upstream NVIDIA function problem;
  direct EOL-410 = dead on both routes.

Direct results on 2026-12-15 settled Wall 3: ultra returned the **identical**
`503` JetStream error direct, bolt the **identical** DEGRADED error (same
function id) direct, kimi a `503` router-queue limit direct (overloaded),
ising timed out direct too. The fault sits in NVIDIA's function layer behind
both doors; bypassing Cloudflare changes nothing. These models are not EOL -
their ids are live in the NIM catalog - they are degraded/overloaded right now
and may recover.

The same direct check was then turned into **discovery**: NIM text-generative
models not active in `opencode.json` (absent or stubbed) and not already tested
this run are direct-tested; direct PASS candidates are confirmed through the
gateway, and direct+gateway PASS candidates are ADDed active under
`cloudflare-ai-gateway` on `--apply` (`--no-discover` skips the phase).
Direct PASS + gateway FAIL candidates are reported but not added - OpenCode
calls through the gateway, so they would be broken where it matters.

Discovery candidates on 2026-12-15 (7 absent from config):
`bigcode/starcoder2-15b` and both `google/gemma-3-*` failed direct (404);
`z-ai/glm-5.3-flash` timed out direct; and three passed **both** routes -
`qwen/qwen4-35b-a3b` (new on NIM, missing from the gateway catalog list),
`thinkingmachines/inkling-2-mini`, and `thinkingmachines/inkling-2-small`.
The three were added to the live config with targeted entries (backup
`opencode.json.pre-add-discovery-20261215T235520`), bringing the gateway
listing to 13. A full `--apply` was intentionally not run: it would have
stubbed the degraded-but-recoverable group along with everything else.

Also on 2026-12-15, the `plan` agent - still pointing at the down ultra model
from the Wall 2 incident - was repointed to
`cloudflare-ai-gateway/nvidia/nemotron-3.5-lightning-30b-a3b` (PASS, and
already the global default), with agent and command descriptions updated in
sync. Backup: `opencode.json.pre-repoint-plan-20261215T234223`. Ultra was not
stubbed; it stays listed in case NVIDIA recovers it.

### 4.3 Updated skill: `prune-cloudflare-models` (2026-12-16)

Workers AI was re-pruned (free models only, as the skill's built-in catalog
and round-trip test already enforce: models not on the Workers Free plan
error out and are excluded). Two consecutive full runs agreed exactly:
64 text models tested, **13 PASS**, 51 ERR, 0 quota, 0 timeout. The failures
are a wall of upstream deprecations (many dated 2026-11-20), no-such-model,
not-entitled-for-this-account, and `glm-5.3` explicitly "not available on the
Workers Free plan". The surviving 13:

```text
@cf/meta/llama-3.1-70b-instruct
@cf/meta/llama-3.1-8b-instruct-fp8-fast
@cf/meta/llama-3.1-70b-instruct-fp8-fast
@cf/meta/llama-3.2-3b-instruct
@cf/meta/llama-3.3-70b-instruct-fp8-fast
@cf/mistral/mistral-7b-instruct-v0.1
@cf/mistralai/mistral-small-3.1-24b-instruct
@cf/google/gemma-4-26b-a4b-it
@cf/ibm-granite/granite-4.0-h-micro
@cf/zai-org/glm-4.7-flash
@cf/aisingapore/gemma-sea-lion-v4-27b-it
@cf/openai/gpt-oss-120b
@cf/openai/gpt-oss-20b
```

The first run exposed a real bug (Wall 1 again, different provider): the
script wrote the correct 13-entry whitelist but only ever *added* display
names to `provider.cloudflare.models`, never removing stale entries. The
config still held 17 explicit model entries, and `opencode models` listed all
17 - including 4 upstream-deprecated models the whitelist had just excluded.
The script and its `SKILL.md` were patched so `--apply` prunes the `models`
dict down to exactly the whitelist set. The re-run then reported
`models (13 entries)` and the CLI listing verified clean: exactly the 13
above, no stale entries. Backups:
`opencode.json.pre-prune-20261216T000316` and
`opencode.json.pre-prune-20261216T000725`.

### 4.4 New skill: `check-opencode-free-models` (2026-12-16)

A deliberately separate, **read-only** skill for the built-in `opencode/*`
free models. It prunes nothing and edits nothing - the operator asked for a
skill to issue occasionally, especially on hitting `Free usage limit reached`,
that only lists which `opencode/*` models are still available.

It lists `opencode models | grep '^opencode/'`, round-trips each model with
`opencode run --model opencode/<id> "Reply with exactly: ok"`, and classifies
PASS / QUOTA-LIMITED (`Free usage limit reached` and kin, checked before
generic errors) / ERR / TIMEOUT. Only PASS models are listed as available;
excluded models appear as aggregate counts only. If a configured agent or the
global default points at a non-PASS `opencode/*` model, it flags that in one
line (informational; it never repoints anything). Options: `--timeout SEC`
(default 90), `--models 'a b c'`.

Two runs minutes apart made the point better than any design doc: the manual
check found 6 available (`big-pickle`, `deepseek-v4.1-flash-free`,
`hy4-flash-free`, `mimo-v2.6-flash-free` quota-limited; `tidepool-alpha-free`
unavailable), while the skill's verification run found 7 - `hy4-flash-free`
and `mimo-v2.6-flash-free` back, `nemotron-3.5-super-vl-free` newly limited.
Quota pools are per-model and rolling; the list is a snapshot, which is
exactly why the skill re-checks live every time and stores nothing.

## 5. Diagnosis (or: The List Was Never the Territory)

Five root causes, one per scar:

1. **Reasoning output is not missing output.** `reasoning_content` first,
   `content` later (if the token budget allows). Any tester with a small
   budget and a content-only check manufactures false deaths - and false
   deaths in a prune script become real deaths in the listing.
2. **Each provider gates its listing differently.** Whitelist gates the
   built-in catalog for the classic prune providers; the gateway provider
   needs `{name, status: deprecated}` stubs (`name` required); explicit
   `models` entries list regardless of whitelist on at least the Workers
   provider. One mechanism does not fit all, and the script's own success
   message is not evidence - `opencode models` output is.
3. **Gateway and direct NIM share a backend.** Identical errors (same
   JetStream ack timeout, same DEGRADED function id) on both routes localized
   the 2026-12-15 failures to NVIDIA's function layer, not Cloudflare routing.
   The gateway was relaying upstream faults faithfully.
4. **Catalog leaks are structural.** The built-in gateway catalog shows ids
   the `custom-nvidia` upstream has never served (`gpt-6.3-astra` 404s, and
   would 404 forever). They are hidden by stubs, not fixed.
5. **Free quotas are per-model weather.** The `opencode/*` pools limited and
   un-limited individual models between two checks minutes apart, while
   `big-pickle` stayed limited in both. Any static available-list rots
   immediately.

| Provider | Listing gate | Usable test route |
|---|---|---|
| nvidia / kenari / openrouter / cloudflare | `whitelist` (catalog) + explicit `models` entries always list | provider API direct |
| cloudflare-ai-gateway | `{name, status: deprecated}` stubs; whitelist ignored | gateway `custom-nvidia` (all NVIDIA traffic) |
| opencode (built-in) | n/a - read-only check, nothing pruned | `opencode run --model opencode/...` |

## 6. Preliminary Assessment

- Definitively gone: `mistralai/mistral-large-4-1t-a52b` on `custom-nvidia`
  (EOL-410, absent from the NIM catalog) and the `gpt-6.3-astra` leak (404,
  not an NVIDIA model at all). Both stubbed.
- Degraded, not dead: `nemotron-3-ultra-550b`, `nemotron-3.5-bolt`,
  `kimi-k3.1-pro`, `ising-calibration` (and `glm-5.3-flash` via gateway)
  fail on both routes but remain in the NIM catalog with no EOL signal.
  They were left unstubbed on purpose; upstream degradation has recovered
  before, and a stubbed-then-recovered model is invisible until someone
  re-tests.
- Workers AI is stable at 13 on the free plan across two runs a week apart;
  the 2026-11-20 deprecation wave did most of the pruning for us.
- `opencode/*` availability churns minute to minute; treat every list as a
  timestamped snapshot.

## 7. Solution Summary

| Skill | Action | Writes config? | Mechanism |
|---|---|---|---|
| `prune-cloudflare-ai-gateway-models` | created 2026-12-09, extended 2026-12-15 | yes, on `--apply` only | gateway test (reasoning-aware) + stub pruning; direct NIM cross-check for failures; NIM discovery additions gated on direct+gateway PASS |
| `prune-cloudflare-models` | updated 2026-12-16 | yes, on `--apply` only | whitelist prune **and** `models`-dict prune to the whitelist set (bug fix) |
| `check-opencode-free-models` | created 2026-12-16 | **never** | live round-trip per `opencode/*` model; list PASS only, excluded as counts |

Standing policy from this work: NVIDIA traffic goes through the Cloudflare
gateway; direct NIM is screening and diagnosis. A model is added only when it
works on the route OpenCode will actually call.

## 8. Verification Plan

Verification was executed, not planned hypothetically. Record:

- Gateway skill, 2026-12-09: full-catalog test 12 PASS / 17 tested; apply
  logic dry-run on a config copy produced exactly the 12 active models.
- Gateway listed models, 2026-12-15: 6 of 12 PASS; all 6 failures retested
  once and reproduced identically before any stubbing decision.
- Direct NIM, same day: catalog 33 ids; degraded four failed direct with
  matching/analogous errors; discovery candidates 3 PASS direct and PASS
  gateway; additions verified in `opencode models` (13 gateway models).
- Workers AI, 2026-12-16: two full runs, identical 13 PASS; after the
  models-dict patch, `opencode models | grep '^cloudflare/'` verified at
  exactly 13 with the 4 stale deprecated entries gone.
- `opencode/*` check: manual run and skill verification run minutes apart
  disagreed on 3 models - the expected transient-quota behaviour, and the
  reason the skill re-checks live instead of storing results.

```bash
opencode models | grep '^cloudflare-ai-gateway/'
opencode models | grep '^cloudflare/'
opencode models | grep '^opencode/'
~/.config/opencode/skills/prune-cloudflare-ai-gateway-models/prune-cloudflare-ai-gateway-models.sh --test
~/.config/opencode/skills/prune-cloudflare-models/prune-cloudflare-models.sh --test --apply
~/.config/opencode/skills/check-opencode-free-models/check-opencode-free-models.sh
```

## 9. Pending Actions

- Restart OpenCode sessions so the running TUI picks up the `plan` repoint,
  the discovery additions, and the Workers whitelist/models pruning.
- Re-test the degraded gateway group (ultra, bolt, kimi, ising, glm-flash)
  when NVIDIA recovers; stub only if the failures persist across retests.
  `plan` no longer depends on ultra, so there is no urgency.
- `build`/`general` agents still point at `opencode/big-pickle`, which was
  quota-limited at both checks on 2026-12-16. Repoint only on explicit
  request; the check skill flags it each run.
- Audit the kenari/openrouter prune scripts for the same models-dict bug
  found in the Workers script on 2026-12-16 (their CLI listings showed more
  models than their whitelists during the 2026-12-09 session). Not yet
  confirmed in their apply code.
- Fleet hosts: all opencode.json edits this session are this-host only.
  Re-run the prune/check skills per host via the SSH mesh if wanted elsewhere.

## 10. Recommendations

1. **Test reasoning models like reasoning models.** Budget at least 256
   tokens and accept `reasoning_content` or a `finish_reason`. A prune that
   cannot tell thinking from dying will eventually prune a model it needs -
   ideally not the `plan` agent's, again.
2. **Match the pruning mechanism to the provider, then verify the listing.**
   Whitelist, stub, and explicit-`models` entries gate in different ways per
   provider. Trust `opencode models` output after apply, never the script's
   own summary line.
3. **Diagnose across routes before pruning.** One direct-route retest turns
   "the gateway is broken" into a labelled root cause and stops transient
   upstream degradation from becoming permanent config damage.
4. **Keep listing and pruning as separate skills.** The read-only check is
   safe to issue any time a quota wall appears; the prune skills stay
   opt-in via `--apply`, targeted stubs for the definitively dead, and
   recoverable degradation left alone.
5. **Back up before every config write** (the skills write
   `opencode.json.pre-prune-<timestamp>`), and prefer targeted edits over a
   full `--apply` when the failure set may be weather rather than climate.

Generated with Muse Ember 1.1 Free by OpenCode

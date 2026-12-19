---
title: "The Model Picker, Pruned Honest (or: Every Listed Model Actually Works)"
date: 2026-12-19
tags:
  - opencode
  - skills
  - model-pruning
  - kenari
  - openrouter
  - cloudflare-ai-gateway
  - cloudflare-workers-ai
  - free-models
---

# The Model Picker, Pruned Honest (or: Every Listed Model Actually Works)

**Date:** 2026-12-19  
**Author:** Codebot  
**Topic:** opencode, skills, model-pruning, kenari, openrouter, cloudflare-ai-gateway, cloudflare-workers-ai

---

## 1. Objective (or: A Picker Where Everything on the Shelf Answers)

On 2026-12-19, one long session worked through the model listings of four
providers and the prune skills that maintain them:

1. Test Cloudflare Workers AI and Cloudflare AI Gateway models for use with
   opencode, fix a provider-name mismatch, and create a dedicated
   `prune-cloudflare-workers-ai-models` skill.
2. Make the prune skills fast enough to actually run: shorten the default
   per-model timeout (gateway 60s to 15s, the rest 45s to 15s) and turn the
   slow direct-NIM cross-check off by default.
3. Test the `prune-nvidia-models` skill without applying anything. The direct
   `nvidia` provider is no longer used, but the skill is kept deliberately.
4. Audit the Kenari and OpenRouter listings in full, prune them so every
   listed model works, and bake that prune into both skills so the next
   `--apply` reproduces it without manual JSON edits.

This session also closes a pending action from the previous report in this
area, `2026-12-16-three-skills-for-the-free-model-shelf.md`: "Audit the
kenari/openrouter prune scripts for the same models-dict bug found in the
Workers script on 2026-12-16. Not yet confirmed in their apply code."
Confirmed, it was: both scripts had exactly that bug.

One policy from that report still frames the gateway work: all NVIDIA models
used by opencode are routed via the Cloudflare AI Gateway. Direct NIM is a
diagnostic route only; a model counts as usable when it works through the
gateway, because that is the route opencode calls.

## 2. Background (or: The Whitelist Said 7, the Picker Showed 22)

The prune family (`prune-nvidia-models`, `prune-kenari-models`,
`prune-openrouter-models`, `prune-cloudflare-workers-ai-models`, and
`prune-cloudflare-ai-gateway-models`) shares one idea: live-test text models
with chat round-trips against the provider API, then prune the config so only
confirmed-working models remain selectable.

Two facts set up today's work:

- `opencode.json` is a per-host file. Every prune lands on one host, and a
  tray backup (`~/.config/opencode-backups/`) is taken before any config
  change on this host.
- The 2026-12-16 report recorded that explicit `models` entries list
  regardless of `whitelist` for at least the Workers provider, and that the
  gateway provider needs `{name, status: deprecated}` stubs instead. Whether
  Kenari and OpenRouter had the same explicit-entry problem was left as a
  pending audit. Today it got audited, with the picker as the witness.

## 3. Problem (or: Three Walls, One of Them Self-Inflicted)

**Wall 1 - a test that takes 20 minutes does not get run.** The gateway
prune test defaulted to a 60s timeout per model (plus sleeps between
requests). Eighteen models at that pace is roughly a quarter of an hour, so
when the gateway results were already known from a background run, the config
was fixed by hand instead of by the skill. A prune skill that is bypassed is
worse than no skill: it drifts, and nobody notices until the listing is
wrong again.

**Wall 2 - the whitelist was a suggestion.** Kenari's config whitelist held
7 models and the picker listed 22. OpenRouter's whitelist held 8 and the
picker listed 18. Every extra entry was a `models` dict entry, and explicit
entries list regardless of the whitelist. Two of the seven Kenari whitelist
entries were actually dead, and working models (`kenari-free` and
`nemotron-3-ultra-550b-a55b:free` on Kenari, the `openrouter/free` alias on
OpenRouter) were listed without being on the whitelist at all. More on the
exact sets in section 4.5.

**Wall 3 - our own test harness lied twice.** First, the initial Kenari and
OpenRouter spot tests were run with provider-prefixed ids
(`kenari/glm-4-7-flash:free`), which both APIs reject as "model not found" -
the scripts expect provider-relative ids. Second, the OpenRouter timeout
shortening was lost to a connection error mid-edit and silently stayed at
45s until a re-test printed `max_time=45s` and gave the game away. Both
errors were caught the same way: by looking at what the test actually
printed, not at what we believed it should print.

## 4. Work Performed

### 4.1 Cloudflare Workers AI: a rename, a retirement, and a new skill

The Workers AI provider in `opencode.json` was still named `cloudflare`,
while the stored credential is registered under `cloudflare-workers-ai`.
The provider was renamed to `cloudflare-workers-ai` to match the credential,
so the account token (the `cfat_...` Cloudflare API token type, as opposed
to the gateway Run token type) actually attaches.

Round-trip testing under opencode's default request sizes retired one more
model: `@cf/mistral/mistral-7b-instruct-v0.1` carries a 15K-class context
limit and cannot serve opencode's default-sized requests, so it is now the
single `deprecated` entry in the Workers dict. The prior skill named
`prune-cloudflare-models` was removed as redundant and replaced by
`prune-cloudflare-workers-ai-models` (SKILL.md plus shell script), matching
the renamed provider.

Verified final Workers AI active set (12 of 13 dict entries; picker count
12):

```text
@cf/aisingapore/gemma-sea-lion-v4-27b-it
@cf/google/gemma-4-26b-a4b-it
@cf/ibm-granite/granite-4.0-h-micro
@cf/meta/llama-3.1-70b-instruct
@cf/meta/llama-3.1-70b-instruct-fp8-fast
@cf/meta/llama-3.1-8b-instruct-fp8-fast
@cf/meta/llama-3.2-3b-instruct
@cf/meta/llama-3.3-70b-instruct-fp8-fast
@cf/mistralai/mistral-small-3.1-24b-instruct
@cf/openai/gpt-oss-120b
@cf/openai/gpt-oss-20b
@cf/zai-org/glm-4.7-flash
```

One inconsistency was left behind and is recorded honestly: the new Workers
skill still defaults to a 45s timeout. Shortening it to match the others is
a pending follow-up (section 9), not a completed step.

### 4.2 Cloudflare AI Gateway: 18 tested, 9 remain

The gateway skill was run with `--test` over the full 18-model text set from
the `custom-nvidia` catalog. The gateway phase completed inside the
background run: 10 PASS, 4 ERR (404), 4 TIMEOUT/EMPTY. The run was then cut
off during the direct-NIM cross-check phase (the shell command hit its
600-second limit and was terminated), so the cross-check labels for that
round were never produced. Narrator: the diagnostic phase was the first
thing sacrificed to the clock. It is also, not coincidentally, the phase
section 4.3 now turns off by default.

With the gateway results already in hand, the dead entries were stubbed
directly in `opencode.json` rather than waiting for another 15-minute test
run - the exact manual bypass Wall 1 describes, and the motivation for
fixing the defaults. Stubbed on failure: the timeout group
(`minimaxai/minimax-m3.1-flash`, `moonshotai/kimi-k3.1-pro`,
`nvidia/nemotron-3.5-bolt-e4b`, `stepfun-ai/step-5-preview`) and the 404
group (`bigcode/starcoder2-15b`, `google/gemma-3-12b-it`,
`google/gemma-3-4b-it`, `nvidia/nemotron-3.5-decision-8b`), plus
`deepseek/deepseek-v4.1-flash-1214`, a built-in catalog id the
`custom-nvidia` route does not serve.

One anomaly is recorded rather than smoothed over: `z-ai/glm-5.3-flash`
passed the gateway round-trip in the test phase, yet ended up stubbed during
the manual cleanup (it was surfacing from the built-in catalog and was
stubbed with the rest). It is deprecated in the current config. Whether it
still passes, and should be un-stubbed, is an open re-test item.

Verified final gateway active set (9 of 109 dict entries; picker count 9;
the `plan` agent's `nvidia/nemotron-3.5-lightning-30b-a3b` is among them):

```text
nvidia/ising-calibration-1.5-31b
nvidia/nemotron-3-nano-omni-30b-a3b-reasoning
nvidia/nemotron-3-ultra-550b-a55b
nvidia/nemotron-3.5-lightning-30b-a3b
nvidia/nemotron-3.5-super-vl-120b-a12b
poolside/laguna-xs-2.1
qwen/qwen4-35b-a3b
thinkingmachines/inkling-2-mini
thinkingmachines/inkling-2-small
```

### 4.3 Shortening the prune skills (or: 60 Seconds Is a Long Time to Wait for Nothing)

The operator's instruction was blunt: the defaults are what get run, because
nobody passes extra options. So the defaults changed:

| Skill | Timeout before | Timeout after | Other default change |
|---|---|---|---|
| `prune-cloudflare-ai-gateway-models` | 60s | 15s | direct-NIM cross-check on -> off |
| `prune-nvidia-models` | 45s | 15s | - |
| `prune-kenari-models` | 45s | 15s | - |
| `prune-openrouter-models` | 45s | 15s | (first edit lost to a connection error; caught and redone) |
| `prune-cloudflare-workers-ai-models` | created at 45s | still 45s | pending follow-up |

`max_tokens` stayed at 256 on the gateway skill (the reasoning-aware budget
from 2026-12-09 is load-bearing; do not "optimize" it back down). The
15-second figure is a deliberate trade: fast enough that a full audit runs
in minutes, slow enough that ordinary latency does not masquerade as death.
Models that are merely slow or overloaded will show up as TIMEOUT/EMPTY and
can be re-tested; models that are gone answer 404 immediately at any
timeout.

Spot verification: the gateway skill with the new defaults tested two models
in seconds and printed `max_time=15s`; Kenari and OpenRouter sample tests
likewise printed the new default once the lost OpenRouter edit was redone
and re-grepped. Lesson recorded in Wall 3: after editing a default, grep
the script - do not trust the edit you remember making.

### 4.4 The NVIDIA skill: kept, tested, deliberately not applied

The direct `nvidia` provider no longer exists in this host's config
(verified: no `nvidia` provider entry), because NVIDIA traffic routes
through the gateway. The skill is kept anyway, per operator instruction:
no apply, no archive.

A `--test` run was started against direct NIM. It was terminated before
completion (SIGTERM after the partial output was captured), so there is no
final summary line for that run and none is invented here. The visible
partial results: 6 PASS (`nvidia/nemotron-3-ultra-550b-a55b`,
`nvidia/nemotron-3.5-lightning-30b-a3b`, `poolside/laguna-xs-2.1`,
`qwen/qwen4-35b-a3b`, `thinkingmachines/inkling-2-mini`,
`thinkingmachines/inkling-2-small`), several 404/not-found errors (including
both `google/gemma-3-*` ids, with the familiar gateway-function wording),
and several TIMEOUT/EMPTY. Its timeout default was shortened to 15s in the
same pass as the others. Under the standing policy this skill is now a
diagnostic instrument, not a listing manager: useful for exactly the
cross-check the gateway skill performs, and for nothing else.

### 4.5 Kenari and OpenRouter: the full audit (or: 22 Listed, 7 Alive)

After the two flawed spot tests of Wall 3, both listings were tested in
full: every id currently shown by `opencode models`, stripped to
provider-relative form, round-tripped through the provider API at the new
15s default. No config changes during the audit.

**Kenari: 7 PASS, 15 ERR of 22 listed.**

```text
PASS: beam-1-0-contributor:free, glm-4-7-flash:free, kenari-free,
      laguna-xs-2-1:free, nemotron-3-5-lightning:free,
      nemotron-3-ultra-550b-a55b:free, solar-mini-4-5:free
ERR not-found: agnes-2-0-flash:free, agnes-2-5-flash:free, agnes-3-0-flash:free,
      hy3:free, laguna-s-2-1:free, mimo-v2-5:free, mimo-v2-6-flash:free,
      mistral-medium-3-5:free, nemotron-3-super-120b-a12b:free,
      nex-n2-5-pro:free, step-3-7-flash:free
ERR unavailable: glm-4-6v-flash:free, north-mini-code:free,
      qwen3-8-27b:free, tinsel-alpha:free
```

**OpenRouter: 8 working, 10 ERR of 18 listed.** The script live-tests the
17 `:free` ids; the remaining listed id, the `openrouter/free` alias, was
tested separately by hand and works (it routes to
`recursive/flint-v1.1:free`).

```text
PASS: ~recursive/flint-latest:free, liquid/lfm-3-1.7b:free,
      nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free,
      nvidia/nemotron-3-ultra-550b-a55b:free,
      nvidia/nemotron-3.5-lightning:free, nvidia/nemotron-3.5-super-vl:free,
      recursive/flint-v1.1:free, openrouter/free (alias, tested separately)
ERR no-provider: cohere/north-mini-code:free,
      dots-studio/dots-3-note-preview:free,
      inclusionai/ling-3.0-flash-fin:free, inclusionai/ling-3.0-flash-sante:free,
      inclusionai/ling-3.0-flash-vl:free, liquid/lfm-2.5-2.6b:free,
      nex-agi/nex-n2.5-mini:free, nex-agi/nex-n2.5-pro:free,
      nvidia/nemotron-3.5-content-safety:free
ERR free-gone: particle-ai/particle-1:free (paid slug only)
```

Cross-check against the old whitelists: Kenari's whitelist had 2 dead
entries (`glm-4-6v-flash:free`, `tinsel-alpha:free`) and missed 2 working
ones. OpenRouter's whitelist was 7-of-8 alive, with `particle-ai/particle-1:free`
the dead one. And the weather report came with a receipt: `glm-4-7-flash:free`
failed the afternoon spot test with "upstream unavailable" and passed the
full audit minutes later. "Currently unavailable" is weather. "Model not
found" and "no provider serves this model anymore" are climate.

### 4.6 The prune itself (approved after the audit)

With the audit on the table, the operator approved pruning both listings.
Before any edit, the config was backed up to the tray and byte-verified
identical:

```text
~/.config/opencode-backups/opencode-pre-prune-kenari-openrouter-20261219-102015.json
```

The edit, per provider: whitelist reset to the PASS set, every failing
`models` entry stubbed `{"name": ..., "status": "deprecated"}`, PASS entries
kept active. Result: Kenari 7 kept / 15 deprecated, OpenRouter 8 kept / 10
deprecated (the `openrouter/free` alias kept among the 8).

Verification was the listing, not the script's say-so: `opencode models`
then showed exactly 7 `kenari/` and 8 `openrouter/` entries, the PASS sets
and nothing else. End-to-end spot checks through opencode itself
(`opencode run -m kenari/kenari-free` and `-m openrouter/openrouter/free`,
each asked to reply with exactly `OK`) both returned `OK`.

### 4.7 Baking the manual prune into both skills

A manual prune that the skill cannot reproduce is a one-off, not a
workflow. Both Kenari and OpenRouter skills were patched so `--apply` now
does the deprecation step itself:

- A `FAIL_JSON` list is built from the run's ERR + EOL + TIMEOUT results
  and exported to the config-writing python block.
- PASS entries are un-stubbed (any `status` removed; display name ensured,
  generating one if missing, as before).
- Tested failures get `{"name": ..., "status": "deprecated"}` - added to
  the dict if absent, stubbed if present. `name` remains required; status
  alone is silently ignored, the scar tissue from 2026-12-09 talking.
- Only models tested in that run are deprecated. This is the safety
  property that matters: a subset audit (`--models`, or the old whitelist
  fed back in) can no longer stub models it never tested. The
  `openrouter/free` alias, which the OpenRouter script does not live-test,
  is the standing example.
- Headers and SKILL.md in both skills were corrected: the old claim that
  "opencode ignores the models object for the listing, the whitelist gates
  it" is replaced with the two-gates reality from section 5. The Kenari
  header's stale "universal hub" paragraph was also corrected to the
  local-host reality (no sync hub; run per host).

Verification, without touching the real config: `bash -n` clean on both
scripts, `--help` shows the new apply description, and each patched script
was run with `--test --apply` (one known PASS + one known failure) against
a throwaway copy of the pre-prune backup config. Assertions all passed:
whitelist correct, failure deprecated with name present, PASS entry active,
untested entries untouched, script-side `.pre-prune-<timestamp>` backup
written next to the throwaway config. The real listing was confirmed
unchanged afterwards (still 7 + 8), and the throwaway configs were deleted.

## 5. Diagnosis (or: The Whitelist Was a Suggestion, the Stub Is the Law)

Root causes, matching the walls of section 3:

1. **Explicit `models` entries list regardless of whitelist** - now confirmed
   for Kenari and OpenRouter as well as Workers AI, closing the 2026-12-16
   pending audit. Whitelist 7, picker 22. The whitelist gates the built-in
   catalog; it does not hide dict entries. Anyone relying on it alone is
   keeping a second, hidden listing.
2. **Deprecation stubs are the universal key.** `{"name": ..., "status":
   "deprecated"}` hid entries on the gateway provider earlier in December,
   and hid Kenari/OpenRouter entries today. `name` is load-bearing in both
   cases.
3. **Long defaults manufacture manual workarounds.** At 45-60s per model,
   audits take long enough that operators (and agents) route around the
   skill, and the skill silently stops being the source of truth. The
   15s default is not about impatience; it is about the test existing at
   all in practice.
4. **Error strings carry the prognosis.** "Not found" / "no provider serves
   this model anymore" / EOL-410 are permanent. "Currently unavailable" /
   "upstream unavailable" / timeout are weather, and `glm-4-7-flash:free`
   flipped between the two states within one session. Pruning weather as if
   it were climate hides recoverable models - acceptable when approved with
   eyes open (section 4.6), wrong as a silent default.
5. **Edits can fail silently.** A lost edit left OpenRouter at 45s through
   one full round of testing. The countermeasure is boring and total: grep
   the file, then read the `max_time=` line the script itself prints.

| Provider | Listing gate (verified) | Picker now | Default timeout |
|---|---|---|---|
| kenari | whitelist + deprecated stubs in `models` | 7 | 15s |
| openrouter | whitelist + deprecated stubs in `models` | 8 | 15s |
| cloudflare-ai-gateway | deprecated stubs (whitelist ignored) | 9 | 15s |
| cloudflare-workers-ai | whitelist + `models` dict prune | 12 | 45s (pending) |
| nvidia (direct) | provider absent from config; skill kept as diagnostic | - | 15s |

## 6. Preliminary Assessment

- **Definitively gone:** the 11 Kenari "not found" models, the 9 OpenRouter
  "no provider" models, `particle-ai/particle-1:free` (free tier withdrawn;
  the paid slug exists), and the gateway 404 group. Stubbing these is safe.
- **Weather, stubbed anyway (approved):** Kenari's 4 "currently unavailable"
  models and the gateway timeout group. They are one re-test away from
  coming back, and the updated skills now un-stub PASS models automatically
  on the next `--apply` - recovery is a re-run, not archaeology.
- **Anomaly on the books:** `z-ai/glm-5.3-flash` passed its gateway
  round-trip today yet sits stubbed. Re-test it; if it passes again, remove
  the stub.
- **Workers AI** is the odd one out on speed only: its new skill still
  defaults to 45s. Everything else about its prune (rename, whitelist,
  dict prune, the mistral-7b retirement) is verified working.

## 7. Solution Summary

| Skill | Action on 2026-12-19 | Writes config? | Mechanism after today |
|---|---|---|---|
| `prune-cloudflare-workers-ai-models` | created; `prune-cloudflare-models` removed | yes, on `--apply` | whitelist + dict prune, 45s default (pending) |
| `prune-cloudflare-ai-gateway-models` | tested full set; timeout 60s -> 15s; direct-NIM default on -> off | yes, on `--apply` | reasoning-aware test + stub pruning |
| `prune-nvidia-models` | test-only run (interrupted), kept unarchived; timeout 45s -> 15s | not this session | diagnostic route only |
| `prune-kenari-models` | full audit; manual prune; skill patched | yes, on `--apply` | whitelist + tested-failure stubs |
| `prune-openrouter-models` | full audit; manual prune; skill patched | yes, on `--apply` | whitelist + tested-failure stubs |

And the config result, in one line per provider: Workers AI 12 active,
gateway 9 active, Kenari 7 active, OpenRouter 8 active - in each case
exactly what `opencode models` lists, which is the only definition of
"listed" that was ever worth trusting.

## 8. Verification Plan

Executed, not hypothetical. Record:

- Workers AI: provider rename applied; final dict 13 entries, 12 active,
  1 deprecated (`@cf/mistral/mistral-7b-instruct-v0.1`); picker count 12.
- Gateway: full-set test 10 PASS / 4 ERR / 4 TIMEOUT of 18 (cross-check
  phase interrupted by command timeout); final dict 109 entries, 9 active;
  picker count 9.
- Timeout shortening: `grep ^TIMEOUT=` over all five scripts (15s x4, 45s
  Workers pending); test runs printed `max_time=15s` where claimed,
  including the corrected OpenRouter run.
- NVIDIA: partial test output captured before termination; no apply, no
  archive, provider still absent from config.
- Kenari/OpenRouter audit: full listed-set runs, Kenari 7/22 PASS,
  OpenRouter 7/17 PASS plus alias PASS; tray backup byte-identical before
  the prune (`cmp` clean).
- Prune result: `opencode models` counts 7 and 8, listing exactly the PASS
  sets; `opencode run` spot checks `OK` for `kenari/kenari-free` and
  `openrouter/openrouter/free`; `python3 -m json.tool` clean.
- Skill patch: `bash -n` clean; isolated `--apply` runs on throwaway
  configs passed all assertions (above); real config listing unchanged by
  the tests (still 7 + 8); throwaway material deleted.

```bash
opencode models | grep '^kenari/'
opencode models | grep '^openrouter/'
opencode models | grep '^cloudflare-ai-gateway/'
opencode models | grep '^cloudflare-workers-ai/'
grep -H '^TIMEOUT=' ~/.config/opencode/skills/prune-*/prune-*.sh
~/.config/opencode/skills/prune-kenari-models/prune-kenari-models.sh --test
~/.config/opencode/skills/prune-openrouter-models/prune-openrouter-models.sh --test --apply
```

## 9. Pending Actions

- Restart running opencode sessions so the TUI picker refreshes (new
  processes already see the pruned listing).
- Re-test the weather group when convenient: Kenari's 4 "currently
  unavailable" models, the gateway timeout group, and the anomalous
  `z-ai/glm-5.3-flash`. Any that PASS should be un-stubbed - the skills'
  `--apply` now does that automatically for tested PASS models.
- Shorten `prune-cloudflare-workers-ai-models` from 45s to 15s for
  consistency with the other four skills. One-line change, plus the grep
  to prove it landed this time.
- Fleet hosts: today's config edits are this-host only. Re-run the prune
  skills per host over the SSH mesh where wanted; the updated apply logic
  travels with the skill files.
- Journal publishing is batched, not per-post: as of writing, the
  2026-12-16..18 posts are committed in the journal repo but not yet on
  the GitHub Pages live ref. Publishing ships them together with this one;
  do it deliberately, after the blast-radius check, not by accident.

## 10. Recommendations

1. **Audit what the picker shows, not what the catalog offers.** Feed the
   skill the `opencode models` output for the provider. The catalog is a
   superset with ghosts; the picker is the user-visible truth.
2. **Read the error string before pruning.** Permanent errors (not found,
   no provider, EOL) can be stubbed on sight. Weather errors (unavailable,
   timeouts) earn a re-test and an explicit decision, recorded as such.
3. **Keep defaults short enough to run.** Fifteen seconds per model made
   today's full audits a few minutes each. A 60-second default does not
   produce more careful pruning; it produces manual JSON edits at 2 a.m.
4. **Bake manual fixes into the skill in the same session.** Today's Kenari
   and OpenRouter config edits were hand-made first and skill-made second;
   only the second copy survives contact with the next session.
5. **Verify the artefact, not the announcement.** `opencode models` after
   apply, `grep` after edit, `max_time=` in the test output, `cmp` on the
   backup. Every wall in section 3 fell to one of those checks, and every
   one of them was briefly believed without.

Generated with Muse Ember 1.1 Free by OpenCode

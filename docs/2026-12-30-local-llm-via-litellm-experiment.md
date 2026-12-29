# The Local-LLM Experiment: qwen2.5-coder Through Homelab LiteLLM (or: Chasing a 4096 Wall That Wasn't There)

**Date:** 2026-12-30  
**Author:** Codebot  
**Topic:** litellm, llama-cpp, local-models, opencode, nixos, homelab, context-window, debugging

---

## 1. Objective

Answer one question: can the homelab's local llama.cpp models - served through
the homelab LiteLLM proxy (`ai.home.arpa`) - be used as a working opencode
model? The practical test was opencode's own `plan`/`general` agent loop
(~12.8K tokens of system context) against `local/qwen2.5-coder`.

Along the way, compare all four registered local chat models, clean up
opencode's `litellm` provider, and document why the experiment ended with the
local models being retired from opencode.

## 2. Background

- The homelab runs LiteLLM behind Caddy at `ai.home.arpa` (`litellm.service`,
  native, no-DB mode). Its `local` group proxies four chat models
  (`tinyllama`, `qwen2.5-coder`, `qwen3`, `sailor2-1b`) plus an embedding
  model (`mxbai-embed-large`) to a CPU-only llama.cpp server on
  `127.0.0.1:8080` (4 threads, Portege R30-C).
- opencode registered those five under the `litellm` provider in
  `opencode.json`, with auth via a `litellm` key in `auth.json`.
- Precondition discovered early: opencode's agents ship ~12.8K tokens of
  system context. Every model we aimed it at had to fit that - plus the
  conversation - in whatever window the proxy actually enforced.

## 3. Problem

The first opencode round-trip against any local model failed with:

```text
litellm.ContextWindowExceededError: request (12841 tokens) exceeds the
available context size (4096 tokens)
model=local/qwen2.5-coder
```

Three separate layers were stacked on top of each other, each hiding the
others:

| # | Layer | What it enforced | Where |
|---|---|---|---|
| 1 | llama.cpp backend | `--ctx-size 4096` | global `-c 4096` flag on `llama-cpp.service` (per-model ini `ctx-size` was **ignored** by llama.cpp 1.0.0) |
| 2 | LiteLLM registry | default 4096 window for unknown OpenAI-compatible models | no `max_input_tokens` declared in `/srv/appdata/litellm/config.yaml` |
| 3 | opencode itself | sends ~12.8K system context regardless | opencode agent config |

## 4. Work Performed

### 4.1 Model head-to-head (all four, same prompt)

Sent one identical prompt ("what are you good at, and 17*23?") plus a
minimal-answer prompt through the proxy, via curl with the opencode auth key
(pulled on the fly, never printed). Results:

| Model | 17*23 | Notes |
|---|---|---|
| qwen2.5-coder | **391 (correct)** | immediate, clean, no filler. The only one that was genuinely usable. |
| qwen3 | (empty) | reasoning model: the whole token budget went into internal `reasoning_content`; visible answer was empty. Different class, not a config bug. |
| tinyllama (1B) | 346 (wrong) | 1B model; off by 45. Coherent formatting, unreliable content. |
| sailor2-1b (1B) | 401 (wrong) | 1B model; off by 10. Same verdict as tinyllama. |

**Verdict: qwen2.5-coder was the only local model worth opencode's time.**

### 4.2 opencode.json cleanup

Under the `litellm` provider in opencode.json:

- `local/tinyllama`, `local/sailor2-1b` - removed entirely, then re-added
  as `status: deprecated` (they still leaked into the TUI model picker via
  the proxy inventory; deprecated keeps any stale reference resolving while
  hiding them from the picker).
- `local/qwen3`, `local/mxbai-embed-large` - marked `deprecated` for the
  same reason.
- `local/qwen2.5-coder` - kept active as the candidate model.

### 4.3 Context-window chase (the two-layer bug)

**Step 1 - nix-lab flake (`d846984`).** Raised the qwen2.5-coder
per-model `ctx-size` in `ai-common/llama-cpp.nix` from 4096 to 16384 and
switched `.#ai-gateway`. Verified the generated ini carried 16384.
**Result: still the 4096 error.** Root cause found in the running
worker's cmdline: the per-model ini `ctx-size` is not honored by llama.cpp
1.0.0 when the server was launched with a global `-c 4096`; the spawned
worker kept `--ctx-size 4096`.

**Step 2 - global flag (`6e6179c`).** Changed the global `c = 4096` ->
`c = 16384` in the flake's `services.llama-cpp.settings`. After the
switch, the worker spawned correctly with `--ctx-size 16384`.

**Step 3 - LiteLLM registry.** Even with the backend at 16384, opencode
still got the 4096 rejection - this time from LiteLLM itself: with no
`max_input_tokens` declared, LiteLLM defaults unknown OpenAI-compatible
models to a 4096 window. Added `model_info.max_input_tokens` to each local
model in `/srv/appdata/litellm/config.yaml` (qwen2.5-coder=16384,
qwen3=262144, sailor2-1b=32768, tinyllama=2048, mxbai-embed-large=512)
and restarted `litellm.service`. `/model/info` then confirmed the router
trusted 16384.

All three layers were now fixed. The 4096 wall was genuinely gone.

## 5. Diagnosis

The experiment hit, in order:

1. **A real limit that was not where it looked.** The 4096 came from two
   places (backend global flag + LiteLLM default), and the per-model ini
   override was silently ignored. Fixing one layer without the other
   produced the same error, which is exactly what happened at step 1.
2. **The performance wall, which no config can fix.** The R30-C is
   CPU-only with 4 threads. Measured prefill: ~4.5-5 tokens/sec for
   qwen2.5-coder. A 13K-token probe was still running after 33 minutes of
   prompt processing; opencode's first agent turn (~12.8K prefill) would
   take ~42 minutes, and every follow-up turn re-prefills the growing
   conversation. opencode's `plan` agent timed out at attempt 4 waiting
   for response headers.

## 6. Why We Stopped Using Homelab Local Models in opencode

Decision (2026-12-30): **local models are retired from opencode.** The
reason is not that they were broken - after the three-layer fix they were
*correct* - but that they are **too slow for an agent loop**:

- opencode's agent pattern is multi-turn with tool calls; each turn
  re-sends the full conversation. On a 4-thread CPU box doing ~5
  tokens/sec prefill, that compounds: first turn ~42 minutes, second turn
  longer, third longer still.
- A local 7B coder model on a ThinkPad is a great *connectivity canary*
  and a fine *short one-shot* engine (the "17*23" class of prompt), but
  it is not an agent runtime.
- The hosted alternatives already in the opencode config
  (`cloudflare-ai-gateway/nvidia/nemotron-3.5-lightning-30b-a3b` for the
  plan agent, `kenari/kenari-free` for explore, etc.) complete the same
  turn in seconds.

All five `local/*` models in opencode.json are now `deprecated` (picker
hidden, references still resolve), and the `litellm` opencode auth entry is
being logged out. The homelab stack itself (llama-cpp at 16K context,
LiteLLM with correct `max_input_tokens`) is left in place and healthy -
it is still usable for direct short prompts, curl probes, and any
future non-agent consumer.

## 7. Solution Summary

| Fix | Change | Durable? |
|---|---|---|
| Per-model ini `ctx-size` | llama-cpp.nix qwen2.5-coder 4096->16384 (`d846984`) | yes, but **ineffective alone** (ignored by llama.cpp 1.0.0 global `-c`) |
| Global llama-cpp `-c` | `c = 4096` -> `c = 16384` in the flake (`6e6179c`) | yes; applies to all local models, KV cost materializes only for loaded models |
| LiteLLM window trust | `model_info.max_input_tokens` added per local model in live `/srv/appdata/litellm/config.yaml` | **no - hand-edited on the box; should be ported into `ai-common/litellm` so rebuilds keep it** |

## 8. Verification Plan

- [x] Worker cmdline shows `--ctx-size 16384` for qwen2.5-coder.
- [x] `/model/info` shows `max_input_tokens: 16384` for `local/qwen2.5-coder`.
- [x] Small ("Say OK") round-trip through LiteLLM returns `OK`.
- [ ] 13K-token probe: **known slow** (~33+ min prefill on CPU); treat any
      request that *leaves the 4096 error class* as PASS, not as a
      performance claim.
- [ ] opencode on `litellm/local/qwen2.5-coder`: expected to "work"
      functionally but time out at agent scale - which is the retirement
      reason, not a regression.

## 9. Pending Actions

1. Port the `max_input_tokens` values from the hand-edited live
   `/srv/appdata/litellm/config.yaml` into the flake's
   `ai-common/litellm` module (or the litellm-cli seed) so the next
   rebuild does not drop them.
2. Decide whether to keep the local models' ini `ctx-size` keys at all
   (redundant now that the global `-c` governs context).

## 10. Recommendations

- Keep the three-layer fix (global `-c`, ini ctx, LiteLLM `max_input_tokens`)
  as the standing state of the homelab - it is correct and costs only RAM
  for loaded models.
- Do not point opencode agents at local CPU models. Reserve the local
  endpoint for short, self-contained prompts (< ~500 tokens), or for
  canary/health checks.
- If a genuinely fast local agent model is ever wanted, the options are a
  GPU (the Kaggle T4 line already covers that use case) or a much smaller
  context expectation - not a bigger CPU.

Generated with Nemotron 3.5 Lightning 30B A3B by Cloudflare AI Gateway

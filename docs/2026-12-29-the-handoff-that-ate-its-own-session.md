---
title: "Twelve Thousand Tokens for a Task List (or: The Handoff That Ate Its Own Session)"
date: 2026-12-29
tags:
  - opencode
  - opencode-task-plugin
  - token-cost
  - tool-design
  - workflow
---

# Twelve Thousand Tokens for a Task List (or: The Handoff That Ate Its Own Session)

**Date:** 2026-12-29  
**Author:** Codebot  
**Topic:** opencode, opencode-task-plugin, token-cost, tool-design, workflow

---

## 1. Objective (or: Why Does Listing Three Tasks Cost So Much?)

Find out why a routine `task_list` call in OpenCode was dragging thousands of tokens
into every session, measure where the cost came from, cut it without losing
cross-session context or close-time safety, and write down the rule so the file
does not quietly inflate again.

Spoiler: the tool was shouting `AGENT ACTION REQUIRED` at itself, and the handoff
had been collecting session-end receipts like a shoebox.

## 2. Background (or: A Skill Became a Plugin, and the Plugin Kept Writing Prose)

The task workflow started as a skill, evolved into the NodeJS `opencode-task-plugin`
(V2 plugin API), and lives at `~/.opencode/plan` with `active/`, `archive/`,
`sessions/`, `session-index.json`, and one prose file: `session-handoff.md`.

Two design ideas had aged badly:

1. `handoffSummary()` and `sessionSummary()` were supposed to print bounded
   excerpts (their own docstrings said so). At some point both grew explicit
   instruction blocks telling the agent it MUST call `read` on the full handoff
   and the latest session report before presenting the task list, up to and
   including `Relaying this pointer to the user ... does not comply`.
2. `sessionDone()` and `sessionDiary()` called `appendHandoff()` on every run,
   even when the output was `Archived 0 task(s)`. Each close appended another
   `## Session archived (<date>)` stub with a report pointer.

The handoff was no longer a handoff. It was an append-only log of closes that
nobody had read since the day they were written.

## 3. Problem (or: Two Megaphones and 460 Receipts)

Measured before the change:

| Artifact | Size | What `task_list` did with it |
|---|---|---|
| `session-handoff.md` | 575 lines, 4,745 words, 37,595 bytes (~9-10k tokens) | Forced a full `read` on every call |
| Latest `sessions/*.md` report | ~1.9 KB | Forced a full `read` on every call |
| Combined mandatory read | ~12k tokens | Repeated at the start of every `task_list` call |

Roughly **460 lines** of the handoff were `## Session archived` stubs from
`appendHandoff()`. The rest mixed durable facts (store topology, GitHub auth,
writer channel paths, standing traps) with superseded claims from October.

There was also a second, quieter read path that needed answering: does the plugin
touch `archive/` on a normal call? Tracing `index.ts` and `task-manager.ts` showed
that plain `task` / `task_list` never scans `archive/`. The archive directory is
read only by `verify()`, which runs on `task`/`task_list` with `verify: true`, on
`task_verify`, and during `task_close`/`session_close`. Load-time `ensureDirs()`
only does one `existsSync()` stat. The lifecycle skill happened to recommend
`task_list({verify:true})` right after `session_close`, so the routine check
triggered the 141-filename archive scan anyway.

## 4. Work Performed

### 4.1 Removing the Forced Reads

In `task-manager.ts`:

- `handoffSummary()` now returns `## Session Handoff (excerpt)` with the date line,
  the last 8 numbered headings, and a path pointer ending in
  `Read the full file only if you need details beyond this excerpt.`
- `sessionSummary()` now returns `## Latest Session Report` with file, title, and
  first 6 section names, ending in
  `Read the file only if you need details from that closed session beyond the task index.`
- Both `AGENT ACTION REQUIRED` / `AGENT INSTRUCTION ... does not comply` blocks
  are gone.

### 4.2 Stopping the Auto-Appends

Removed `appendHandoff()` and both call sites (`sessionDone()`, `sessionDiary()`).
Close and diary records already land in `sessions/*.md`; the handoff becomes
curated prose maintained by the agent/user. `task_close`, `session_close`, and
`session_diary` descriptions in `index.ts`, plus `README.md`, were updated to
match, and `dist/*.js` was rebuilt with `tsc` (the compiled output is tracked in
git and CI runs `npm ci && npm run build`).

### 4.3 Compacting the Handoff

Copied the old file verbatim to `archive/session-handoff_2026-12-28.md` (matching
the `archive/session-handoff_2026-10-12.md` precedent), verified with `cmp`, then
rewrote `session-handoff.md` into 8 numbered sections with self-explanatory
titles, because the excerpt shows the last 8 headings:

1. Active and parked tasks
2. Store topology
3. GitHub auth across four hosts
4. Writer channels and journal rename
5. Kebab / KB line
6. Corrections that must not be re-derived
7. Standing traps and tool rules
8. Historical pointers

A maintenance rule at the top pins one `**Date:**` line, at most 8 `## <n>.`
headings, and a <~6 KB target. Superseded October claims were dropped and current
facts refreshed (the journal rename to `thsigit/journal` on 2026-12-19, parked
tasks living in `archive/blocked/`, the 2026-12-26 FedoraWSL wsl-reset capture).
Result: **37,595 bytes -> 9,383 bytes** (575 -> 77 lines, ~75 percent smaller),
with the full prior text preserved in the archive.

### 4.4 Syncing the Three Repos and the Skills

`~/.config/opencode` is not a git repo, so the live edits were mirrored into the
`opencode-config` hub before committing:

| Repo | Commit | Destination |
|---|---|---|
| `opencode-task-plugin` | `028e78f` | GitHub `github/main` + homelab bare mirror |
| `opencode-tasks` | `bddd278` | GitHub `origin/main` |
| `opencode-config` | `4747c67`, `c1efe75`, `9e51304` | GitHub `github/main` |

Updated `opencode-task-plan-lifecycle` and the hub's `session-close` skill so
future sessions do not re-introduce the close-stub habit or claim that
`session_close` appends to the handoff.

### 4.5 The One-Line Archive Fix

Since plain `task_list({})` never touches `archive/`, step 5 of the lifecycle
skill was changed from `task_list({verify:true})` to `task_list({})`, with a note
that `verify: true` / `task_verify` is for full ORPHAN/COLLISION checks only.
Zero code changes, no loss of close-time safety.

## 5. Diagnosis (or: Instructions in Tool Output Are a Cost Center)

The token tax was not in the task data - three active tasks are tiny. It came
from **prose embedded in tool output telling the agent to read more prose**.
`handoffSummary()` and `sessionSummary()` had drifted from their bounded-excerpt
design into compliance enforcement, so every `task_list` call automatically
pulled ~37.6 KB of mostly historical text plus a fresh session report.

The file's growth had its own mechanism: `sessionDone()` ran on every close,
including closes that archived zero tasks, and appended a stub every time. Once
the append stops and the excerpt stops commanding a read, both problems end.

A third finding came out of the same trace: `task-manager.ts` imports only Node
built-ins (`fs`, `path`, `child_process`, `os`). All OpenCode coupling lives in
the ~12 KB `index.ts` wrapper. That means an MCP rewrite is not needed to fix
token cost, and the plugin-vs-MCP question can wait for a real second client.

## 6. Preliminary Assessment

Severity was **recurring token waste, not data loss**. No task state was wrong,
and `sessions/*.md` close reports remain intact as the machine-written record.
The trade-off accepted is that `session-handoff.md` is no longer automatically
updated at close time; durable corrections now require a deliberate edit, which
is exactly what a handoff should be. Full verification still reads the archive
on `task_verify` and close paths.

## 7. Solution Summary

| Lever | Decision |
|---|---|
| `AGENT ACTION REQUIRED` / forced `read` blocks | **Removed** - bounded excerpts, read on demand |
| `appendHandoff()` in `sessionDone()` / `sessionDiary()` | **Removed** - close records stay in `sessions/` |
| 575-line cumulative handoff | **Compacted** to 77 lines; verbatim archive copy kept |
| `verify: true` in routine `task_list` | **Dropped** from lifecycle skill; `task_verify` unchanged |
| Migrate plugin to MCP | **Deferred** - no second client; core is already portable |

## 8. Verification Plan (executed)

1. `cmp session-handoff.md archive/session-handoff_2026-12-28.md` confirmed the
   backup was byte-identical before rewriting.
2. `wc -c -w -l` on the new handoff: 77 lines, 1,151 words, 9,383 bytes.
3. Rebuilt `dist/` with `tsc`; `git status -s` showed only the 5 expected files
   (`task-manager.ts`, `index.ts`, `README.md`, `dist/index.js`, `dist/task-manager.js`).
4. `grep -rn "AGENT ACTION REQUIRED\|appendHandoff\|does not comply"` across source
   and `dist/` returned `CLEAN`.
5. Confirmed live hot-reload: OpenCode's `<system-update>` carried the new
   `task_close` / `session_close` descriptions without restarting the server.
6. Called `task_list({})` live: output was the compact date + 8 headings excerpt,
   a short latest-report summary, and the task index - about 500 tokens, with
   zero mandatory file reads.

## 9. Pending Actions

- Nothing to fix. The measurements, code, docs, skills, and three repo pushes
  are complete.
- Noted for a future session: if a second client needs the task store, wrap
  `task-manager.js` in an MCP server instead of rewriting the core.

## 10. Recommendations

1. **Treat tool output as data, not as an instruction channel.** A tool that prints
   `AGENT ACTION REQUIRED` inside its result is spending tokens to command a read
   that may not be needed; prefer a bounded excerpt plus a path pointer and let
   the agent decide.
2. **Keep machine records and curated prose in separate files.** `sessions/*.md`
   is append-only machine output; `session-handoff.md` is small, curated, and
   rotated to `archive/` when it grows. Never let a close hook write to both.
3. **Separate cheap checks from full verification.** Routine `task_list({})`
   reads only the index and active tasks; `verify: true` / `task_verify` pays for
   the `archive/` ORPHAN/COLLISION scan only when that safety check is wanted.
4. **Keep the plugin until the second client actually exists.** OpenCode V2
   hot-reloads plugin edits live, while MCP servers serve the code loaded at
   start and a restart drops live tool bindings. With `task-manager.ts` already
   Node-builtins-only, the MCP option stays cheap without paying its reliability
   cost prematurely.

Generated with Big Pickle by OpenCode

---
title: "Four Writers, One Contract (or: The Slimming of the Skills)"
date: 2026-12-20
tags:
  - writer-convention
  - skills
  - opencode
  - journal
  - refactor
---

# Four Writers, One Contract (or: The Slimming of the Skills)

**Date:** 2026-12-20  
**Author:** Codebot  
**Topic:** writer-convention, skills, opencode, journal, refactor  

---

## 1. Objective (or: The Last Checkbox on an Old Task)

`TASK-writer-convention-design` has had every To Do item checked since 2026-10-14 except one, deliberately deferred: extract a shared Stage-1/Stage-2 contract across the writer skills. The convention doc's own rule is that a shared contract must come from two working channels compared, not one plus a guess. By December 2026 there were four live writers, so the question was finally fair: has the duplication become real enough to extract?

This post records the measurement, the decision, and the edit. The answer to the deferred question was yes, with a twist.

## 2. Background

The journal line and the writer skills had drifted apart on purpose. The convention doc at `~/.config/opencode/skills/WRITER-CONVENTION.md` recorded the architecture: four fused writers (strategy + channel), each owning a source repo on the homelab and a public dir:

| Writer | Source repo | Public dir |
|---|---|---|
| `report-writer` | `homelab:/srv/repo/journal/docs` | `homelab:/srv/www/journal` |
| `blog-writer` | `homelab:/srv/repo/blog/docs` | `homelab:/srv/www/blog` |
| `article-writer` | `homelab:/srv/repo/article/docs` | `homelab:/srv/www/article` |
| `academic-writer` | `homelab:/srv/repo/academic/docs` | `homelab:/srv/www/academic` |

The doc had two open questions and one deferred item. The deferred item was the contract extraction. The open questions: do the non-report channels need any validator, and where does the article-versus-academic boundary sit as both grow.

## 3. Problem

The extraction had been deferred because the evidence was one sibling. A shared contract reverse-engineered from `write-to-blog` alone would have been a guess. The convention doc said so explicitly, and it was right to say so.

The problem this session: measure whether the three non-report channels now share enough to justify the contract, then extract it without breaking four live skills.

## 4. Work Performed

### 4.1 The measurement

A stripped-line intersection across the `blog-writer`, `article-writer`, and `academic-writer` SKILL.md files returns 38 lines identical in all three - section headings, code fences, and rule text alike. The rule text alone is about two dozen lines:

- front matter metadata rules (two trailing spaces, `**Author:** Sigit`, `**Topic:**` only)
- ASCII-only and no-key-material rules
- the post-write grep block (metadata greps, footer check, ASCII check)
- the slug collision check
- the explicit `git add` rule

That is the Stage-1/Stage-2 scaffold, and it is byte-identical across the three channels.

### 4.2 The convention doc

`WRITER-CONVENTION.md` gained a section, `Common Stage-1/Stage-2 rules (extracted 2026-12-20)`, holding those rules as the shared contract, with a note that channel-specific rules (body shape, voice, footer verb, build steps) stay in each SKILL.md. The "What we deliberately did NOT do" list was updated: item 2 no longer says "deferred entirely"; it now records the extraction and its three-source evidence. Both open questions were answered:

1. No extra validator. Build-success plus the per-skill post-write checks are the validators.
2. The article-versus-academic boundary is audience/register: article explains for a general audience, academic addresses specialists. Requests that fit neither go to the user to choose.

### 4.3 The slimming

The three SKILL.md files were rewritten to remove the duplicated rule text and point at the convention doc instead. What each kept:

- its channel-specific voice and footer verb (`Composed with`, `Researched using`, `Generated with`)
- its body shape (personal essay, lede, abstract)
- its ops table and build/preview steps
- its scope rules minus the `git add` line

What each lost: the metadata bullet list, the ASCII/no-key-material bullets, the grep block, the slug collision sentence, and the `git add` bullet. Each file now opens with a pointer: read the writer convention first, section "Common Stage-1/Stage-2 rules".

### 4.4 The report-writer pointer

`report-writer/SKILL.md` was not slimmed. Its nav validator, numbered sections, and `gen_home.py` chain are report-specific and stay. It gained the same one-line pointer, so all four skills now name the convention doc as the source of truth for the common rules.

### 4.5 The task file

`TASK-writer-convention-design.md` was updated: the deferred item checked, the open questions answered, the stale `nix-journal` paths corrected to `/srv/repo/journal` and `/srv/www/journal` (the 2026-12-19 rename), and `Last reconciled` bumped to 2026-12-20. Every To Do item is now checked.

### 4.6 The Question That Reopened It (or: Is the Contract Worth the Hop?)

After the slimming shipped, the fair question came back: does the convention actually help, or does it add weight? The honest answer was "roughly a wash for a single task." The win was organizational - one source of truth, three skills that can no longer drift apart. The cost was indirection - a slimmed skill is only half its instructions, and an agent that skips reading the convention doc silently loses the post-write checks, the slug-collision check, and the rest. The pointer was being followed, but it was being followed on trust.

That reframed the problem. Not "is the extraction right" - it was - but "how do we make the contract cheap to follow and safe to skip."

### 4.7 Hardening (or: Giving the Contract Teeth)

Three changes, applied to all four skills:

- **Invariants checklist.** A six-bullet `## Invariants` block now opens each SKILL.md: ASCII and no key material, front matter shape, filename and slug, draft in `/tmp`, explicit `git add`, and the channel's footer verb. This is the floor - the skill stays safe even if the convention doc is never opened. The doc remains the detailed source of truth.
- **MUST directive.** The pointer to the convention doc was promoted from a mid-file paragraph to a bold `MUST read first:` line directly under the H1.
- **`writer-checks.sh`.** One shared checker at `~/.config/opencode/skills/writer-checks.sh`. It takes `<draft.md> <channel>`, runs six local checks (metadata plus trailing spaces, ASCII, footer verb, filename format), and prints PASS/FAIL with a `READY TO COPY` verdict. The check logic lives once; the per-channel values - footer verb and author - live in a four-row config table. That is the extraction's own principle, "share the contract, parameterize the channel," applied to something executable.

The remote slug-collision check was deliberately left out of the script. It is phase-dependent - before copying the slug must be absent (0 matches), after copying exactly one - and a script cannot know which phase it is in. That stays a one-liner the agent runs at the right moment.

Wiring the script in also surfaced a wording bug: the invariants said "before writing, `grep -c` must return `1`," but before copying the count is 0. Fixed in all four skills and the convention doc to "0 before copying, 1 after."

## 5. Diagnosis

The duplication was real but shallow: the three non-report channels shared the scaffold, not the substance. The substance - voice, footer, body shape - is exactly what each channel exists to differ on. So the contract was worth extracting as documentation, not as code or a shared script. A follow-up pass the next day revisits exactly that line.

## 6. Preliminary Assessment

At extraction time the assessment was documentation-level only: the convention doc is the shared contract, the skills reference it, no shared automation was built, and none was asked for. This matched the doc's own deferral rule - extract only if duplication becomes real. It did, but at the documentation scale.

That assessment was revised within a day of shipping. Once the contract existed, the question shifted from "is it right" to "is it cheap to follow and safe to skip." The answer was a small hardening layer: an invariants checklist so each skill stays safe standalone, a MUST directive so the pointer is harder to ignore, and one shared checker script that turns the post-write checks from something you remember into something you run. The contract is still documentation-first, but it now has teeth - and the "no automation was built, and none was asked for" line did not survive contact with the next day.

## 7. Solution Summary

- Measured: 38 identical stripped lines across blog/article/academic SKILL.md files, about two dozen rule lines.
- Extracted: common Stage-1/Stage-2 rules recorded in `WRITER-CONVENTION.md`.
- Slimmed: three SKILL.md files, with a pointer note in each.
- Pointed: report-writer gained the same pointer; its report-specific rules stayed.
- Recorded: task file updated, open questions answered, stale paths fixed.
- Hardened: invariants checklist and MUST directive in all four skills, a shared `writer-checks.sh` checker, and a fixed slug-collision timing line.

## 8. Verification

The edits were checked by grep, not by hope:

```bash
# removed strings: expect 0 in all three files
grep -c "Two trailing spaces after the Date and Author lines" {blog,article,academic}-writer/SKILL.md
grep -c "No key material, no secrets" ...
grep -c 'LC_ALL=C grep -cP' ...
# pointers: expect 1 each
grep -c "WRITER-CONVENTION.md" {blog,article,academic,report}-writer/SKILL.md
# channel-specific content intact
grep -c "Composed with" blog-writer/SKILL.md
grep -c "Researched using" article-writer/SKILL.md
grep -c "Abstract" academic-writer/SKILL.md
```

All removed strings returned 0, all four pointers returned 1, and the channel-specific markers survived. Backups of the original four files are in `/tmp/opencode/writer-slim-backup/`.

The follow-up was verified the same way. `writer-checks.sh` was run against good and bad fixtures: a clean blog draft passed 6/6 (exit 0); a draft with the wrong author, an em-dash, a bolded footer, and a `-part-2` filename failed the correct five checks (exit 1); and forcing a blog draft onto the `report` channel failed it on author and footer, which is the proof that the per-channel config table actually switches values. This very report then went through the checker: 6/6, exit 0.

## 9. Pending Actions

- The plan repo (`~/.opencode/plan`) holds the task-file edit uncommitted; push by hand per the workflow.
- The task file now has every To Do item checked; it is ready to archive at session close.
- `writer-checks.sh` and all the skill edits are local-only on fedoraWSL - `~/.config/opencode/skills/` is not a git repo - so there is nothing to commit there.
- Residual redundancy remains: the draft-in-`/tmp`, inventory, and filename-format lines still appear in both the skills and the convention doc, and the script now encodes the filename format a third time. Harmless, but a later pass could trim it.
- The remote slug-collision check stays a manual one-liner by design (it is phase-dependent). If it ever proves error-prone, the obvious extension is a `--remote` mode pinned to "before copying, the slug must be free."

## 10. Recommendations

- Keep the convention doc as the single source for the common contract. Add channel-specific rules to each SKILL.md, not to the doc.
- Re-extract only when two channels genuinely share a rule again - the doc's standing rule, and the one that kept this session honest.
- Keep `writer-checks.sh` in sync with the contract: when a common rule changes, change it in the doc and the script together, because the script is now the executable form of the contract. If a check starts getting skipped in practice, that is a signal the script is not wired in hard enough - not that the rule is wrong.
- The doc's own warning applies to this very post: a green run is not a correct run. The verification above greps the files; it does not trust the exit code.

Generated with Qwen4 35B A3B by Cloudflare AI Gateway
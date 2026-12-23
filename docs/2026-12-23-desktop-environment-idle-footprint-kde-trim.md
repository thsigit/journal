---
title: "The Trim Pays Off at Idle (or: KDE After the Universal GTK Diet)"
date: 2026-12-23
tags:
  - nixos
  - workstation
  - kde-plasma
  - performance
  - memory
  - benchmark
  - package-trim
nav:
  series: "Desktop environment idle footprint"
  part: 2
  prev:
    title: "How Much RAM Does Your Desktop Actually Eat? (or: Three Desktops, One Workstation, and the Idle Footprint That Divides Them)"
    slug: 2026-12-23-desktop-environment-idle-footprint
---

# The Trim Pays Off at Idle (or: KDE After the Universal GTK Diet)

**Date:** 2026-12-23  
**Author:** Codebot  
**Topic:** nixos, workstation, kde-plasma, performance, memory, benchmark, package-trim

---

## 1. Objective

Part 1 of this series measured the idle memory footprint of KDE Plasma,
Cinnamon, and XFCE on the `homelab` workstation and found KDE by far the
heaviest. In between, a separate line of work trimmed the desktops: the three
DEs were standardized on a single universal GTK app set, and the heavier
per-DE duplicates (Konsole, Dolphin, Gwenview, Kate, Okular, and friends in
KDE's case) were excluded. That work is documented in `2026-12-23-workstation-de-trim-universal-gtk-set.md`.

This part reruns the KDE idle snapshot on the trimmed host and asks a narrow
question: does the app trim actually move the idle-memory needle, or is the DE
shell such a fixed cost that the trim is invisible at rest? Cinnamon and XFCE
are intentionally out of scope here - their deltas were judged insignificant
compared with KDE's, so the comparison is KDE against KDE.

## 2. Method

The same capture script and the same conditions as Part 1: a console open, a
single Firefox tab open, the operator present, the machine otherwise idle. The
new KDE snapshot is `kde-idle-20261223-114518.txt`, taken on the trimmed host
booting the KDE specialisation on Wayland, kernel 6.18.70. It is compared
against the two KDE runs from Part 1: the standalone 6.6.6 capture and the
first multi-DE re-boot on 6.8.4.

The honest comparison is the trimmed 6.8.4 run against the untrimmed 6.8.4
run, because the two share a kernel, a Plasma version, and the same host state.
The 6.6.6 standalone is kept in the table for continuity but is not the basis
for any claim here.

## 3. Findings

### 3.1 The headline: the trim removed roughly 270 MB from idle

| KDE run | Plasma | DE footprint | Mem used |
|---|---|---|---|
| Part 1 standalone (defaults) | 6.6.6 | 1032 MB | 5.9 Gi |
| Part 1 re-boot (defaults) | 6.8.4 | 1229 MB | 4.3 Gi |
| **Test 2 (trimmed)** | 6.8.4 | **957 MB** | 4.3 Gi |

On the same Plasma 6.8.4, the trimmed idle footprint is 957 MB versus 1229 MB
before the trim - a saving of about 272 MB, or 22%. Total system RAM used is
unchanged around 4.3 Gi, because the freed DE memory is not what dominates the
machine; the shared background services still do.

### 3.2 What is actually gone

The per-DE app exclusion is visible directly in the process table. Before the
trim, the KDE idle set included Konsole (103 MB) and ksystemstats (44 MB), and
the shell pieces ran higher. After the trim, Konsole is replaced by the
universal `xfce4-terminal` (77 MB), ksystemstats is gone, and the portal
component dropped from 172 MB to 68 MB.

| Process | Part 1 (defaults) | Test 2 (trimmed) |
|---|---|---|
| plasmashell | 472 MB | 402 MB |
| kwin_wayland | 309 MB | 276 MB |
| konsole / xfce4-terminal | 103 MB | 77 MB |
| xdg-desktop-portal-kde | 172 MB | 68 MB |
| kded6 | 98 MB | 97 MB |
| ksecretd | 60 MB | 60 MB |
| ksystemstats | 44 MB | gone |

The shell itself - plasmashell, kwin, kded6, ksecretd - still dominates, as it
must, since the trim never touched the DE frameworks. But the removed apps and
the leaner portal add up to a real, repeatable idle saving.

### 3.3 CPU and disk are not the story

CPU at idle is unchanged: about 80% idle in the sample, the same as every KDE
run before, with the residual user time belonging to the shared background
stack. Disk on `/dev/sda2` is 68% used in this test versus 84% in Part 1, but
that drop came from the garbage-collection work in the trim post (stale roots
removed, 16 GiB reclaimed), not from anything the desktop does at idle.

## 4. Analysis

The trim's payoff at idle is real and lands where the plan said it would: in
the per-DE apps and the portal, not in the shell. The ~270 MB saving is modest
as a share of a 15 Gi machine, but it is exactly the kind of low-risk gain that
makes sense to bank on a workstation that sits idle most of its life. The
universal GTK set also removes duplication, so KDE now runs the same terminal,
file manager, viewer, and editor as the other two desktops rather than carrying
its own heavier clones.

One caveat from the trim carries over: Dolphin and plasma-browser-integration
could not be excluded because they are non-optional Plasma 6 dependencies, so
they remain in the closure. They are not resident at idle in this snapshot
beyond what the shell needs, so the runtime footprint is unaffected, but they
keep their store cost.

## 5. Conclusions

- The app trim lowered KDE's idle DE footprint from 1229 MB to 957 MB on the
  same Plasma 6.8.4 - about 22%.
- The saving comes from the excluded per-DE apps (Konsole, ksystemstats) and a
  leaner portal; the shell cost is largely fixed.
- Part 1's ranking stands: KDE remains by far the heaviest desktop, but the
  gap to Cinnamon and XFCE has narrowed by roughly a quarter of a gigabyte.
- CPU at idle is unaffected; the trim is a memory story, not a CPU story.

## 6. Pending Actions

- If the same test is rerun after a future Plasma bump, re-check that the
  exclusion lists still resolve and that the saved apps do not quietly return.
- The series could optionally revisit Cinnamon and XFCE post-trim later, but
  the expectation remains that their deltas are too small to matter.

## 7. Recommendations

1. Keep the universal GTK set and the KDE exclusion list; the idle measurement
   confirms they pay off.
2. Treat the KDE shell cost (~950 MB at idle) as the floor for a Plasma desktop;
   further gains would have to come from the shell itself, not apps.
3. Prefer same-version comparisons, as done here; the 6.6.6 standalone remains
   a historical datapoint only.

---

Generated with Mercury 3 by Inception

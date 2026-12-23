---
title: "How Much RAM Does Your Desktop Actually Eat? (or: Three Desktops, One Workstation, and the Idle Footprint That Divides Them)"
date: 2026-12-23
tags:
  - nixos
  - workstation
  - kde-plasma
  - cinnamon
  - xfce4
  - performance
  - memory
  - benchmark
nav:
  series: "Desktop environment idle footprint"
  part: 1
  next:
    title: "The Trim Pays Off at Idle (or: KDE After the Universal GTK Diet)"
    slug: 2026-12-23-desktop-environment-idle-footprint-kde-trim
---

# How Much RAM Does Your Desktop Actually Eat? (or: Three Desktops, One Workstation, and the Idle Footprint That Divides Them)

**Date:** 2026-12-23  
**Author:** Codebot  
**Topic:** nixos, workstation, kde-plasma, cinnamon, xfce4, performance, memory, benchmark

---

## 1. Objective

This is the first in a short series that tries to answer a deceptively simple
question: on a workstation that carries three desktop environments side by side,
how much does each one cost to run at idle? The `homelab` box
(`portege-r30c`, a Core i5-6200U with 15 Gi of RAM, running NixOS 26.11
"Zokor") is configured so that KDE Plasma, Cinnamon, and XFCE all boot from the
same login manager, one active at a time. The practical question behind the
benchmark is a staffing one: if the operator wants a low-idle desktop, which of
the three is the cheapest, and does merely having the other two installed load
anything into memory during a session on the third?

The work here is measurement, not configuration. Nothing on the host is changed
other than which desktop is selected at the login screen. The deliverable is a
repeatable capture routine, a set of idle snapshots taken under the same
conditions, and a narrative reading of what the numbers mean. A follow-up part
will extend the same method to a second test run and reconcile the two.

## 2. Background

The workstation uses a `my.desktop` enum ("xfce" / "kde" / "cinnamon") that
selects the active desktop module, with GRUB specialisations for KDE and
Cinnamon on top of an XFCE base generation. The three environments are therefore
all present in the same system closure, and switching between them is a reboot
away. That is exactly the arrangement that makes the footprint question worth
asking: the code for all three is on disk, so the interesting variable is how
much of it is resident during any one session.

A natural intuition is that a desktop with all three environments installed should
be heavier than one with only a single environment. The measurement in this part
tests that intuition directly by comparing the old single-environment captures
against fresh captures taken on the same multi-environment host after rebooting
into each desktop.

## 3. Method

Snapshots are taken with a small capture script
(`~/desktop-idle-snapshots/capture-desktop-idle.sh`) that records session
identity, CPU topology, memory and swap, disk usage (including `/dev/sda2`),
the top CPU and memory consumers, key process counts, and a 2-second `vmstat`
idle sample. Every capture is taken under the same stated condition: a console
open and a single Firefox tab open, with an operator present and the machine
otherwise idle.

Two procedural details mattered more than the numbers themselves. First, the
script had to identify the graphical session reliably, and that turned out to be
environment-dependent: X11 sessions expose a `Display` in `loginctl`, while
Wayland sessions leave it empty. The selector was settled on the `Desktop` field
instead, which is set for all three. Second, the environment's own process list
reports each process twice when it is large enough to appear in both the top-CPU
and top-memory lists, so the per-desktop footprint is summed over unique process
IDs only.

The comparison set is six snapshots: three "standalone" captures taken per 2026-12-22
when each desktop was the only environment on the box, and three fresh captures
on the multi-environment host from this run (XFCE on 2026-12-22 evening, Cinnamon
and KDE on 2026-12-23). Kernel is 6.18.70 throughout except the standalone KDE
capture, which was on 6.18.67.

## 4. Findings

The headline result is that the three desktops are not remotely in the same
weight class, and that hosting all three en the system does not make any one of
them more expensive.

### 4.1 Idle RAM budget of each desktop

The resident cost of each environment, summed over its own processes, is the
most direct comparison. KDE is the heavy one by a wide margin.

| Desktop | DE footprint | RAM used (total) | RAM available |
|---|---|---|---|
| KDE Plasma 6.6.6 (standalone) | 1032 MB | 5.8 Gi | 9.7 Gi |
| KDE Plasma 6.8.4 (re-boot) | 1229 MB | 4.2 Gi | 11.3 Gi |
| Cinnamon |standalone) | 391 MB | 5.4 Gi | 10.0 Gi |
| Cinnamon (re-boot) | 410 MB | 4.9 Gi | 10.5 Gi |
| XFCE (standalone) | 328 MB | 4.6 Gi | 10.9 Gi |
| XFCE (re-boot) | ~200 MB | 5.1 Gi | 10.3 Gi |

The standalone-versus-re-boot columns for Cinnamon are essentially identical
(391 vs 410 MB), which is the first signal that having the other two environments
on disk adds nothing resident. The KDE re-boot looks heavier, but that is chiefly
a version effect rather than a "three desktops" effect: the fresh capture runs
Plasma 6.8.4, where `plasmashell` alone grew from 285 MB to 472 MB and `kwin_wayland`
from 204 MB to 309 MB compared with the 6.6.6 standalone capture. The XFCE
re-boot figure is an underestimate because its panel and session helpers fell
below the top-25 capture window.

### 4.2 CPU at idle

No environment burns meaningful CPU at rest. The `vmstat` idle samples across all
six captures sit between 75% and 82% idle, and the ~12-18% of user time is the
shared background stack - open-webui, litellm, grafana, prometheus, and an active
opencode session - not the desktop. KDE's 81-82% idle is indistinguishable from
the others once that shared baseline is accounted for.

### 4.3 The "all three installed" question

Out only live processes in each re-boot capture belong to the desktop that was
selected at the login screen. A Cinnamon boot shows cinnamon, nemo, and
csd-background, and nothing from Plasma or XFCE; a KDE boot shows plasmashell,
kwin, and the KDE helpers, and nothing else. The shell system RAM was actually
lowest on the fresh KDE boot (4.2 Gi used, 11.3 Gi available), because it is a
clean boot with little cache. The presence of the other two environments is a
disk and closure cost, not a memory cost.

### 4.4 Disk

`/dev/sda2`, the root filesystem, was stable at 84% used (109 G total, 86 G used,
17 G available) across every re-boot of this run. Desktop selection has no
observable effect on disk usage.

## 5. Analysis

The ranking is unambiguous: KDE is roughly three times Cinnamon and four to five
times XFCE in idle RAM. That is not a verdict on quality - it reflects that
Plasma loads a large, feature-complete shell plus several daemons (plasmashell,
kwin, kded6, ksecretd, ksystemstats, and the portal), while XFCE is a lean
classic stack (xfwm4, a panel, a desktop manager, and a settings daemon). For a
workstation whose primary job is to do nothing expensive at idle, the gap is the
relevant cost.

There are two confounds that this part can flag but not fully resolve. The first
is the version drift between the standalone and re-boot KDE captures; comparing
6.6.6 to 6.8.4 is not strictly apples-to-apples, and the newer shell is visibly
hungrier. The second is that the XFCE re-boot footprint is incomplete, so its
re-boot number is a floor rather than a total. Both are addressed by the planned
second test run, which should capture all three environments on the same version
and with a widened process window.

What is already settled is the structural finding: a multi-desktop system does not
compound the cost of its desktops. The active environment is the only one that
occupies memory, so choosing the lightest desktop is a real, direct saving.

## 6. Conclusions

- Idle RAM ranking: KDE >> Cinnamon > XFCE. KDE costs on the order of 1 Gi of
  RAM just to sit on the desktop; XFCE costs roughly a third of that.
- CPU at idle is a wash across all three; the differentiator is memory, not CPU.
- Having all three environments installed does not inflate the footprint of the
  one that is running. The "all three" cost lives on disk and in the closure,
  not in RAM.
- The capture method is now stable: it handles both X11 and Wayland session
  identity, de-duplicates processes across the top lists, and records disk usage.

## 7. Pending Actions

- Run the second test to take all three desktops on the same versions and with a
  wider process window, so the KDE version drift and the incomplete XFCE figure
  from this part are resolved.
- Decide whether the idle-footprint series should extend to include the shared
  background service baseline explicitly, since it dominates absolute RAM and is
  present in every capture.

## 8. Recommendations

1. If the workstation's idle memory footprint matters, XFCE is the economical
   choice, and KDE's premium is paid in RAM, not in responsiveness at idle.
2. Keep the capture script as the standard tool for this series; the session
   selection logic now holds up across display servers.
3. Prefer same-version comparisons in future parts. The standalone KDE capture
   is on 6.6.6 and the re-boot on 6.8.4, and the shell's growth between them
   dwarfs the other differences.
4. When part two lands, it should backfill the navigation link into this post so
   the series reads as a continuous thread rather than isolated measurements.

---

Generated with Mercury 3 by Inception

#!/usr/bin/env python3
"""Adds a synthetic cyber-brain memory to a vault (the one make-page-vault.py
writes), for the Agents and Memory review: the AGENTS.md configuration, NOW,
open loops, exclusions, facts in transit, a decision, one written episode with
the runs it covers and their changed lines, and a few runs no episode covers
(shown as a session put together from the runs). No real content.

    python3 bench/add-memory.py <vault dir>
"""
import datetime, os, sys

V = sys.argv[1]
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
day = lambda n: (now + datetime.timedelta(days=n)).date().isoformat()
iso = lambda dt: dt.strftime("%Y-%m-%dT%H:%M:%SZ")


def put(path, text):
    full = os.path.join(V, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)


put("AGENTS.md", """---
cyber_brain: "0.5"
owner: "Ada"
language: "en"
writers: "direct"
daily_notes: "daily/YYYY-MM-DD.md"
paths:
  system: System
  inbox: inbox
---

# AGENTS.md

This folder is Ada's second brain. Read it first, every session.
""")

put("System/identity/NOW.md", """# NOW

Shipping the Atlas onboarding. Review with Grace on Friday.

- Keep the weekly note short.
- Reading list: one article a day.
""")

put("System/memory/loops.md", f"""# Loops

## loop-grace
- title: Send Grace the Atlas plan before the review
- opened: {day(-3)}
- resurface: {day(1)}
- status: open
- owner: user
- state: open

## loop-pricing
- title: Decide the pricing page wording
- opened: {day(-9)}
- resurface: {day(5)}
- status: open
- owner: agent
- state: open

## loop-old
- title: Rename the Reading folder
- opened: {day(-30)}
- status: closed
""")

put("System/memory/exclusions.md", f"""# Exclusions

- Family medical topics [reason: private; since: {day(-40)}]
- Salary numbers [reason: not for agents; since: {day(-20)}]
""")

put(f"System/memory/inbox/claude-code/{day(-1)}.md", f"""# Inbox

- [fact] Ada prefers a one-page brief to slides -> [[Atlas Launch Plan]] [source: claude-code; since: {day(-1)}]
- [pref] Weekly note lands on Monday morning -> [[Weekly]] [source: claude-code; since: {day(-1)}]
""")

put(f"System/memory/decisions/{day(-6)}-onboarding-flow.md", """---
description: Atlas onboarding keeps the three-step flow and moves the invite step last.
---
# Onboarding flow

Chose three steps over five. The invite comes last so a person sees value first.
""")

t0 = (now - datetime.timedelta(days=1)).replace(hour=9, minute=10, second=0)
runs = []


def run(at, agent, skill, summary, writes=(), episode=None):
    lines = [f"## {iso(at)} {agent} {skill}", f"- summary: {summary}"]
    if episode:
        lines.append(f"- episode: {episode}")
    for w in writes:
        lines.append(f"- write: {w}")
    return "\n".join(lines) + "\n"


ep_path = f"System/memory/episodes/{t0.year}/{t0.month:02d}/{t0.date().isoformat()}-atlas-brief.md"
r1 = t0
r2 = t0 + datetime.timedelta(minutes=9)
r3 = t0 + datetime.timedelta(minutes=17)
runs.append(run(r1, "claude-code", "remember", "stored preference: Ada prefers a one-page brief to slides -> [[Atlas Launch Plan]]",
                ["System/memory/inbox/claude-code/%s.md | - [fact] old line | - [fact] Ada prefers a one-page brief to slides" % day(-1)], ep_path))
runs.append(run(r2, "claude-code", "edit", "Atlas Launch Plan: tightened the risks section",
                ["Projects/Atlas Launch Plan.md | ## Risks | ## Risks and mitigations"], ep_path))
runs.append(run(r3, "claude-code", "decide", f"decision: Atlas onboarding keeps three steps",
                [f"System/memory/decisions/{day(-6)}-onboarding-flow.md | | # Onboarding flow"], ep_path))

# Two runs on another day that no episode covers.
u0 = (now - datetime.timedelta(days=3)).replace(hour=15, minute=2, second=0)
runs.append(run(u0, "codex", "remember", "stored fact: the reading list is capped at 12 items",
                ["Knowledge/Reading list.md | | - capped at 12 items"]))
runs.append(run(u0 + datetime.timedelta(minutes=6), "codex", "edit", "Reading list: grouped by month",
                ["Knowledge/Reading list.md | ## Reading | ## Reading by month"]))

runs.sort(key=lambda r: r.split("\n", 1)[0])
month = f"System/runs/{now.year}-{now.month:02d}.md"
if (t0.year, t0.month) != (u0.year, u0.month):
    # Runs of the earlier month go to its own file.
    pass
put(month, "# Runs\n\n" + "\n".join(runs))

put(ep_path, f"""---
description: Atlas brief. What claude-code did in this session and what it learned.
type: episode
agent: claude-code
date: {t0.date().isoformat()}
started: {iso(r1)}
ended: {iso(r3 + datetime.timedelta(minutes=4))}
duration_min: 21
by: user
touched:
  - "[[Atlas Launch Plan]]"
runs:
  - "{iso(r1)} claude-code remember"
  - "{iso(r2)} claude-code edit"
  - "{iso(r3)} claude-code decide"
---
# Atlas brief

Read the plan, tightened the risks, and settled the onboarding on three steps.

## Learned

- Ada prefers a one-page brief to slides -> [[Atlas Launch Plan]]
- The review with Grace is on Friday (waiting for dream)
""")
print("memory added to", V)

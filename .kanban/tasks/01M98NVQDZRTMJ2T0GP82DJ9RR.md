---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9cavqdyzy3wq4gnghyyy5r4
  text: 'Coordinator decision (2026-12-08): the CHILD_RUN refusal is in THIS package, at the mount, the same check as for settings; Agents and Rules add nothing. Condition: it holds on EACH path a child run has to a mutation of `agents` and `rules`: the direct tool, a snippet (`tools.<name>`), and the `graphql` tool on `sah`; one test for each path; it fails CLOSED when the run''s origin is not known. Starts in the lane after hc9q8th (it touches the mount).'
  timestamp: 2026-12-09T02:41:59.230805+00:00
- actor: claude-code
  id: 01m9fva2v47mvp3s6ay87awayd
  text: 'TRIAGE 2026-12-10: READY — the coordinator decided on 2026-12-08 (the refusal is at our mount, on each path, failing closed). The lane it waited for (^hc9q8th) is on main (e73dbbf9). On origin/main b1f2493c, `ChildAgentRun` is used only by settings, models, the marketplace list and the MCP storage, never by the `agents`/`rules` mutations; no commit names ^82dj9rr. watcher/one adds a `parentOnly` mark of the gate (EndpointChangeMarks.Field.parentOnly, ^kkq0vwz) that this card can reuse.'
  timestamp: 2026-12-10T11:27:10.180267+00:00
- actor: wballard
  id: 01m9n2x0dhqafc960qyt1fg954
  text: 'Lane rules (2026-12-12): picked up on main 7fc77ca7, worktree FoundationModelsACPAgent-rules, branch lane/rules. Reading the code first; a landing comment follows.'
  timestamp: 2026-12-12T12:16:02.481254+00:00
- actor: wballard
  id: 01m9n40m4pbdrh3tm1v92ebak1
  text: 'Stopped by the user''s decision of 2026-12-12 (coordinator message: per-field gate, caller trust, document pre-checks and refusals are being removed; no redundant security mechanism; see inventory). Nothing landed for this card. Finding kept for the record: the agents/rules mutations are GraphQL-only; the gate reads the marks of the endpoint, not of the group; Extras c2d9f075 already has a printed-value ceiling (DOCUMENT_TOO_LARGE) for the long-string case.'
  timestamp: 2026-12-12T12:35:29.558197+00:00
- actor: wballard
  id: 01m9n42stc5m9zxc7348vnr538
  text: 'Obsolete: user decision 2026-12-12 (no path or folder protection, no redundant security; the OS sandbox protects files; rule event per call).'
  timestamp: 2026-12-12T12:36:40.908655+00:00
position_column: done
position_ordinal: ffffffffff8f80
title: The `agents` and `rules` tools refuse a change from a child run
---
## Why
A security finding of the earlier session (HANDOFF 2026-12-07, "Decisions that are not in code yet"): the `agents` and `rules` tools have no check for a child run. A child agent run can write an `AGENT.md` (a template) and rule files at the user layer. The `settings` tool and the `marketplaces` operations already refuse a child run with `CHILD_RUN` (D193, `ChildAgentRun`), and ^m9778hf refuses template syntax from a child run in the settings.

A rule file that a child run writes can change what the user's deny rules allow, and an `AGENT.md` is a template that a later run renders.

## What
- Find each write operation of the `agents` tool and of the `rules` tool (add, edit, remove, enable, disable, tag, untag) and the place where this package mounts them for a session.
- A child run gets `CHILD_RUN` for each of them, as for the settings; reads stay.
- A failing test first: a child run writes a rule file at the user layer, and an `AGENT.md`.
- The check is in this package where the tools are mounted, or in Agents and Rules; if it must be in a sibling, send its session the facts through the coordinator.
- Ask the coordinator before the design: the refusal in this package, or in each sibling.

## Acceptance
- A child run cannot add, edit or remove an agent or a rule at any layer.
- The parent session keeps each operation. #security
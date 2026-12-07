---
assignees:
- claude-code
position_column: todo
position_ordinal: b980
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
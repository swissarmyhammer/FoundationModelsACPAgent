---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv9t4p808vbmfrtppda22k
  text: 'TRIAGE 2026-12-10: BLOCKED ON Multitool (a `reasoningEffort` field with `levels` on the session item of `sessions`, changed by `edit session`) and then TestudoApp moving to it — Multitool origin/main has no `reasoningEffort` in Sources; our `settings` endpoint still has it (Settings/SessionReasoningEffortControl.swift on origin/main b1f2493c).'
  timestamp: 2026-12-10T11:27:01.270956+00:00
position_column: todo
position_ordinal: b480
title: The reasoning effort is a field of the session item, not of `settings`
---
## Why
Audit C5, accepted by the coordinator (2026-12-07). `reasoningEffort` and `setReasoningEffort` of the `settings` endpoint are not settings keys: they are the live level of ONE session (`Settings/SessionReasoningEffortControl.swift:9-80`), and a call of the endpoint with no session gives `NO_SESSION`. The same change is the ACP config option of the session (D218, `Agent/ConfigOptions.swift:286`, `:303`).

## When
Late in the order. Waits for Multitool (the field on the session item) and TestudoApp.

## Work
- [ ] The session item of `sessions` has `reasoningEffort` with its `levels`, and `edit session` changes it. The host gives the value and the change through the session table (the same function as the ACP config option, so the two paths cannot differ).
- [ ] A change through `edit session` sends the `config_option_update` to the owner of the session, as the ACP path does.
- [ ] Remove `reasoningEffort` and `setReasoningEffort` from `settings` when TestudoApp uses the session field. Search TestudoApp for callers first.
- [ ] The full `swift test` is green.
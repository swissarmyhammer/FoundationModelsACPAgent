---
assignees:
- claude-code
comments:
- actor: wballard
  id: 01m9n2wza1djv8e7r0g7e3ef39
  text: 'Lane rules (2026-12-12): picked up on main 7fc77ca7, worktree FoundationModelsACPAgent-rules, branch lane/rules. Reading the code first; a landing comment follows.'
  timestamp: 2026-12-12T12:16:01.345889+00:00
- actor: wballard
  id: 01m9n6kfcbd229ydyy3e9crtfe
  text: Landed on main 5b884ba2 by the rules lane (filtered tests green).
  timestamp: 2026-12-12T13:20:44.427623+00:00
- actor: claude-code
  id: 01m9qgda23mdhvg5hzccpj610g
  text: 'Detail of 5b884ba2: RuleRefusalText gives ''The rules check could not be made (reason: <errorType>). The call did not run.'' for a direct call and for a call inside a snippet. The GraphQL field path still uses Rules'' text (told foundationmodelsrules-33; the card''s -4d was not reachable). AskRefusalNotice (_meta kind askRefused, no question, no rule text) shows in the root session when a rule refuses an ask, root or child. Tests: RuleRefusalVisibilityTests (3).'
  timestamp: 2026-12-13T10:50:36.995881+00:00
position_column: done
position_ordinal: ffffffffffc080
title: A failed rule check says the truth, and a refused question to the person is visible
---
## What
From ACPClient's wire trace on main 9e021491 (relayed by the coordinator, 2026-12-10).
1. The refusal text of a failed rule check says both "Try again…" and "A retry of the same call gives the same result". One is false. When the JUDGE failed (no verdict), the text must say that the check could not be made (not that a rule may apply), and give the coded reason. (Check whether the text is ours or comes from FoundationModelsRules; if Rules, send it to that session.)
2. A child's denied ask shows only as a failed `runCode` tool call: nothing asks for the person's attention. Add a notice in the session for "a question to you was refused by a rule check" (visibility, as D78), with no secret in it.

Not in this card: whether the built-in `secrets-out` rule applies to the ask tool at all is the user's decision.

## Acceptance Criteria
- [ ] A judge failure gives a message that says the check could not be made, with the coded reason and no contradiction
- [ ] A rule-refused ask of a child posts a session notice that holds no secret

## Tests
- [ ] A test with a failing judge asserts the message
- [ ] A test with a refused ask asserts the notice
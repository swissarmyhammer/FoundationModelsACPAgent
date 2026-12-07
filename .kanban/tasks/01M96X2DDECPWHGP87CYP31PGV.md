---
assignees:
- claude-code
position_column: doing
position_ordinal: 8c80
title: A close with an open prompt can wait for a compaction of the session
---
## Why
Found in the second review of ^wywc9qn (2026-12-06), from reading the code only. No test shows it yet. The code is older than that card.

`cancelOpenPrompts` in `Sources/FoundationModelsACPAgent/Agent/SessionLifecycle.swift` sends `cancelAll()` and waits for the end of each open prompt before `close()`. Router runs the signals of a session one at a time, and a compaction is a signal too. So `cancelAll()` waits behind a compaction that runs, and only `close()` cancels a compaction. A close by the user with an open prompt can thus wait for the full compaction.

## Work
- [ ] Write a test with a gate in the summarizer, not a time: close a session with an open prompt while it compacts. Use the harness of `SubagentCompactingParentTests`.
- [ ] Test `session/cancel` and the shutdown in the same state, and write on this card what each one does.
- [ ] If the test shows the fault, correct it with no time limit. Each open prompt still gets its answer with the stop reason cancelled.
- [ ] If the fault is not possible, write the reason here and keep the test.
- [ ] If only Router can correct it, write the exact need, and the coordinator asks Router.
- [ ] The full `swift test` is green. #bug
---
assignees:
- claude-code
position_column: doing
position_ordinal: '9380'
title: '`theRootSaysIdleWithNoWorkWhenTheRedrivenRunsEnd(after: .kill)` can fail at a high load'
---
## What
Found during ^wywc9qn (2026-12-06). `RestoredRunStateTests.theRootSaysIdleWithNoWorkWhenTheRedrivenRunsEnd(after: .kill)` failed one time in two runs of 7d5ea39b, with no change of ^wywc9qn.
- Place: `Tests/FoundationModelsACPAgentTests/RestoredRunStateTests.swift:221`
- Message: `Expectation failed: last.saysNoWork && last.backgroundList.isEmpty`
- Load averages: 62.94 57.09 43.39
It did not fail in three wide runs with the change of ^wywc9qn. The cause is not known.

## Work
- [ ] Find the cause: does the agent send the states in a wrong sequence, or does the test look too early? Use a gate to show it, not a time.
- [ ] Check if ^wywc9qn already corrects it (a run settles after the runs that it started).
- [ ] Correct the cause. Do not make a time limit longer, and do not repeat the test until it passes.
- [ ] The full `swift test` is green. #bug
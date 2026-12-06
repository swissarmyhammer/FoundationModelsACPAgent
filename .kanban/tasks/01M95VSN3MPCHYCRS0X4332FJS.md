---
assignees:
- claude-code
position_column: todo
position_ordinal: '8780'
title: A cancel test of a background child run hung one time in a full swift test
---
## Fault
In one full `swift test --skip-build` run (2026-12-06, main 989da009 plus test fixes, load about 28), every test ended except `SessionCancelStopsAllWorkTests.aCancelOfTheRootCancelsItsBackgroundChildRun`. The process was idle with no running thread, and the log stayed empty until a manual `kill`. The same test passed in three other full runs and alone (29.6 s). The hang did not occur again.

## Change
- [ ] Find what the test waits on when it hangs (run the suite in a loop under load; use `--event-stream-output-path` of `swiftpm-testing-helper` to see the open test).
- [ ] Decide if the cause is in the test, in the agent (a cancel of a root that does not reach a background child run), or in a package it depends on.
- [ ] Correct the cause. The test waits on a signal, not on a clock.
- [ ] The suite passes 20 runs in a loop under load. The full `swift test` is green. #bug
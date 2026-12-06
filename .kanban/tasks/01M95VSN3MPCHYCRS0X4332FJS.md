---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m95ztgpp02tye23gp8tqv8e5
  text: |-
    Research (worktree agent-abe0ffe1021499502, based on local main a6ceafb9: origin/main af1b21e0 plus the 8 unpushed commits of the harness gate ^wt1ads5; Router 7d6f637a, Agents d35a526e).

    - Each test of the suite that hung waits first on the `idle` with `cancelled` of the ROOT (`Self.cancel` waits on the collector). The test waits use WatchedValue and ScriptedHold; their cancel and admit paths are correct under the lock, so I found no lost wake-up in the test.
    - Suspect in the agent: `cancelRunningPrompt` (PromptExecution.swift) marks the root for a cancelled `idle` only when `entry.openPrompts` is empty. The owner of the root prompt leaves `openPrompts` only in `promptFinished`, which runs AFTER `PromptStateOwner.promptDidEnd` gave the ledger the `idle` of the prompt (end_turn). The background work keeps the root busy. A cancel in that window sees an open prompt, so `noteCancelledWork` marks only the children; the owner already ended, so it does not end `cancelled`; then the work ends and the root `idle` says `end_turn`. No `cancelled` idle comes, and the test waits for ever.
    - Also fragile: `noteCancelledWork` writes the cancel with `promptEnded(cancelled, started: false)`, which only sets `lastPromptEnd`. A prompt end that comes later (an end in flight) writes over it.
    - The test does not wait for the end of the root prompt before the cancel, so the window is open under load.
    - Next: catch the hang in a loop, and widen the window by a temporary delay to confirm the cause.
  timestamp: 2026-12-06T15:33:38.646138+00:00
position_column: doing
position_ordinal: '8680'
title: A cancel test of a background child run hung one time in a full swift test
---
## Fault
In one full `swift test --skip-build` run (2026-12-06, main 989da009 plus test fixes, load about 28), every test ended except `SessionCancelStopsAllWorkTests.aCancelOfTheRootCancelsItsBackgroundChildRun`. The process was idle with no running thread, and the log stayed empty until a manual `kill`. The same test passed in three other full runs and alone (29.6 s). The hang did not occur again.

## Change
- [ ] Find what the test waits on when it hangs (run the suite in a loop under load; use `--event-stream-output-path` of `swiftpm-testing-helper` to see the open test).
- [ ] Decide if the cause is in the test, in the agent (a cancel of a root that does not reach a background child run), or in a package it depends on.
- [ ] Correct the cause. The test waits on a signal, not on a clock.
- [ ] The suite passes 20 runs in a loop under load. The full `swift test` is green. #bug
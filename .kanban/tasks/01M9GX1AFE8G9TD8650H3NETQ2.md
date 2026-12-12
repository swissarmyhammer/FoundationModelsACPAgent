---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gx2zc1qnxe8bypv5szezd3
  text: 'Kanban confirmed by reading (KanbanGraph.swift:534-539): close() releases the boards only when no operation of the view runs; with a change round, call or subscription start in flight it returns first and releases later. Kanban carded it (close returns only after the holds are released and the watches stopped; ends on cancel; gated test), after its scan-place watch card. It sends the main id for both. Until then our test theCloseOfASessionEndsTheWatchesOfItsBoard is expected to fail sometimes.'
  timestamp: 2026-12-10T21:17:28.833184+00:00
- actor: claude-code
  id: 01m9gyr0fve918xy34xmfgm4z1
  text: 'A second test shows the same leak: SessionToolFactoryTests.theModelRecordsTheAgentAndTheTunnelRecordsTheClaimedPerson left `…/.kanban [package]` watched (also in run W2-final, before today''s merges). Likely the same Kanban close fault; not proved.'
  timestamp: 2026-12-10T21:46:26.683599+00:00
- actor: claude-code
  id: 01m9gzmavrdt5svk5yrzj1kz11
  text: 'Still seen with Kanban c74deeeb (watcher/one 94b6fbe0, 186-test filtered run): theCloseOfASessionEndsTheWatchesOfItsBoard, `.kanban [package]` stayed watched, and `kept.isEmpty` failed. The same test passed in the run just before with the same pins. theModelRecordsTheAgentAndTheTunnelRecordsTheClaimedPerson passed in both runs.'
  timestamp: 2026-12-10T22:01:54.808663+00:00
- actor: claude-code
  id: 01m9h1aak04xejacb1f0e4zxkr
  text: 'Kanban main f46ee5a7 (2171 tests): `await view.close()` returns only after the view released its boards and their watches stopped; it ends on our cancel (the release still happens). Exceptions: a scan-place watcher that another caller is starting stops when its start ends; during KanbanHost.close() the watches end with the host; if a call starts on the view while close waits, the view stays open and close returns. Pin it on watcher/one with the port (^znrqqn1); then theCloseOfASessionEndsTheWatchesOfItsBoard must pass.'
  timestamp: 2026-12-10T22:31:24.000401+00:00
- actor: claude-code
  id: 01m9h4t9s8p04s4nn7q1pfqned
  text: |-
    With Kanban 9b15f314 pinned (watcher/one 1abd59c0) the leak check still fails sometimes. Filtered run of 915 tests: `.kanban [package]` stayed watched in theModelRecordsTheAgentAndTheTunnelRecordsTheClaimedPerson, anUndoInOneSessionDoesNotReverseTheChangeOfAnotherSession and TunnelRuleJudgeTests.aBoardChangeOfAPersonGoesToNoJudge. theCloseOfASessionEndsTheWatchesOfItsBoard passed in that run, and failed in two earlier runs with the same Kanban pin.
    The same run: a USER folder stayed watched [package] after sessionResumeSendsANewReportAndTheReplayHoldsNoStatusUpdate and resumeKeepsTheOutcomeOfEachMCPServerOfTheRequest. SessionResumeTests shows it for 12 tests, also with no source change at 94b6fbe0 plus the new pins. Other runs showed `<home>/synced [package]` in SnapshotInventoryTests and a work folder in ToolModeTests. Not tested with the old pins, so the cause is not known.
  timestamp: 2026-12-10T23:32:33.192048+00:00
- actor: claude-code
  id: 01m9h5tjw65zavhdq84bd4fq4m
  text: |-
    ### implement — stuck
    - evidence: watcher/one 9f7f140a. The leaks of the user folder (13 tests of SessionResumeTests), of `<home>/synced` (SnapshotInventoryTests) and of the ToolModeTests work folder are fixed. The `.kanban` leak stays: run L-final2, 918 tests, 2 issues (TunnelRuleJudgeTests.aBoardChangeOfAPersonGoesToNoJudge, RuleGateTests.anExternalClientStillWritesToTheBoardOfItsSessionAndThePushIsStillDenied).
    - our side is correct: tearDownSession -> SessionSurface.shutdown -> StartedSessionParts.stop awaits each mount close, and the kanban mount close is `await graph.close()`.
    - cause in FoundationModelsKanban 9b15f314 (by reading, not proved by a gated run): `BoardEngine.apply` calls `movedWatch` (BoardEngine.swift:742, :812-828). `movedWatch` starts the watcher of `.kanban/` (:819), then awaits the stop of the old watcher (:821), and `adopt` stores the new one only later (:743). In that window `BoardEngine.stopWatching()` (:506), which `KanbanGraph.close()` reaches through `KanbanHost.performWatchStep`, stops only the old watch and returns. Thus `close()` returns while `.kanban/` is still watched; `adopt` stops it later. Case: a board with no `.kanban/` at the load, a first write, then a close while the batch of that write moves the watcher.
    - need: `stopWatching()` (and `retire()`, `close()`) must wait for a move that runs, or the engine must hold the new watch in its state before the first wait of the move.
    - next: a fix and a gated test in Kanban, then a new pin.
  timestamp: 2026-12-10T23:50:11.078728+00:00
- actor: claude-code
  id: 01m9h5wjcyp4hzkeqkg4dg3yt7
  text: 'Kanban confirmed by reading: close() returns while the moved `.kanban/` watcher is still being replaced (`adopt` stops it later, so it is late, not leaked). Kanban carded it as its next fix, with a gated test of the move; it sends the main id. Affects TunnelRuleJudgeTests.aBoardChangeOfAPersonGoesToNoJudge and RuleGateTests.anExternalClientStillWritesToTheBoardOfItsSessionAndThePushIsStillDenied.'
  timestamp: 2026-12-10T23:51:16.126181+00:00
- actor: claude-code
  id: 01m9h7rykx2ra0518zknhgdrv0
  text: 'CodeContext main 6dc9731: CodeContext.stop() and CodeContextManager.shutdown() return only after the shared FolderWatcher has no route for the folder (a cancelled caller returns without waiting). Break only for a FileEventSubscription conformance/caller: required `cancel()` and `stop() async`. Take it on the next pin move of watcher/one (then ToolModeTests'' event wait can go). Its step-5 branches are being rebased onto it.'
  timestamp: 2026-12-11T00:24:14.717811+00:00
- actor: claude-code
  id: 01m9hb2vtdmf5eet1fje6vrrnb
  text: '2026-12-10: main = 9e021491 (watcher/one + test fixes). Full run width 4 on m5u1: 4006 tests in 441 suites passed, 4 known issues, no stall. Still to take: Kanban''s fix of the .kanban watch move, CodeContext 6dc9731.'
  timestamp: 2026-12-11T01:22:05.261311+00:00
- actor: wballard
  id: 01m9n25qy7qxv0pak4tdhhw026
  text: Kanban waits for the watcher move before close() returns (Kanban 1451f039 and 8436fc73, in our pin 1f6e59e5). Our test theCloseOfASessionEndsTheWatchesOfItsBoard is on main. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:20.135153+00:00
position_column: done
position_ordinal: ffffffffe180
title: The close of a session can return while its board folder is still watched
---
`SessionToolFactoryTests.theCloseOfASessionEndsTheWatchesOfItsBoard` failed one time in a filtered run on watcher/one (2026-12-10, run Y1: 116 tests in 30 suites). After `closeSession`, `<folder>/.kanban` was still watched (owner `package`). Found during ^y022hpv.

Cause, from reading Kanban ce93858 (not proven by a run): `KanbanGraph.close()` releases the boards at once only when `runningOperations == 0`. When a call, a subscription start or a change round of the view runs, `close()` returns, and `operationDidFinish()` releases the boards later. The test writes a task first, so the change round of that write can still run at the close. Kanban gives no public way to wait for that release.

API that Kanban must give: `KanbanGraph.close()` returns only after the view released its boards and the watches of a board that no view holds stopped (or a public `func waitForRelease() async` that the host calls after `close()`).

## Acceptance Criteria
- [ ] Kanban gives the wait, and the pin has it.
- [ ] The close of a session returns only when no folder of its board is watched.

## Tests
- [ ] `theCloseOfASessionEndsTheWatchesOfItsBoard` holds a change round open with a gate at the close, and passes with one read (no sleep, no time limit). #bug
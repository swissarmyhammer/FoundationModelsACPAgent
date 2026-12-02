---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8w0ztkjrfy6pke38bt75523
  text: |-
    ### implement — changed
    - Cause: not a shared path, because each test has its own UUID temp folder. The queue of `TranscriptSearchUpdates` runs at `.utility` priority. When two full suites run at once, the CPU holds that task back. In the load runs, the two tests passed after 35 to 48 s, and they failed at the 90 s read timeout.
    - Not the cause: the deinit. It cancels the worker, but `AsyncStream` gives the buffered changes after a cancel. A test that released the object with two queued changes passed also with the old deinit.
    - Product: the agent owns the object for its full life (`RoutedACPAgent.transcriptSearchUpdates`, a `let`). `session/close` does not release it. `shutdown()` calls `waitUntilApplied()`, which raises the priority, and then `waitForSaves()`. Thus no product change is necessary.
    - Fix: each test that queues a change calls `await updates.waitUntilApplied()` before it reads or polls. This raises the worker to the priority of the test (^6yqbvx6). Files: TranscriptSearchChangesTests, TranscriptSearchUpdatesTests, TranscriptSearchAgentUpdatesTests.
    - Evidence: `swift test --filter TranscriptSearch`: 149 tests passed. Full `swift test`: 3082 tests in 329 suites passed (1 known issue, which the harness test expects).
  timestamp: 2026-12-02T18:41:36.882877+00:00
position_column: done
position_ordinal: ffffffd380
title: TranscriptSearchChangesTests fail when two copies of the suite run at once (shared path)
---
Side finding of card 01M8VSG3WA5C1VTGSN6MGNC4N5. The Testudo coordinator asked for this fix.

## Failure
Two copies of the full suite ran at the same time on one Mac. In 1 of 3 rounds, both copies failed these tests:
- `TranscriptSearchChangesTests.aQueuedHistoryGivesItsChange` (TranscriptSearchChangesTests.swift:316)
- `TranscriptSearchChangesTests.theReconcileGivesItsRemoval` (TranscriptSearchChangesTests.swift:340)

The probable cause is a path that the two processes share.

## Do
- Find the shared path or the shared state.
- Make each test use its own temp folder.
- Prove the fix: run two copies of the suite at the same time.

## Done
Push when the full local `swift test` is green.
#tests #flaky #search
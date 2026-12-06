---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m96nk6s6v637cb8hjdbkt390
  text: |-
    ### research
    - The fault is real. The post of a `send caller` message returns when the Router session of the parent sent its `runMessage` event. The projector of the parent handles that event later, and then gives the outgoing view and the link to the child. The end of the child did not wait for the projector, and `retireSession` then detached the inbox of the child. The views came after the last `idle`, or they were lost.
    - The design: the end of the child (`settleSubagent`) first waits until the projector of the parent handled each output that its Router session sent before (`SessionProjector.handleSentOutputs()`). The mark is the `signalDone` of a cancel of a mail id that names no mail. Router documents that such a signal does nothing else.
    - No deadlock: the projector of a parent never waits for the end of a child. The wait also ends when the Router session closes and when the projector stops.
    - A second fault, in the existing code: `registerSession` let the projector read the events of a child before the child had its parent link. The first `running` of the child could then have no route, and it was lost. This made `HotResumeTests.theNewConnectionOwnsTheRootAfterAHotResume` and `RedriveInterruptedRunsTests.theReplayOpensTheOriginalCallWhenNoHistoryWasWritten` hang one time each under heavy load.
  timestamp: 2026-12-06T21:54:07.782398+00:00
- actor: claude-code
  id: 01m96pdng7tvj0bjmq9595a08t
  text: |-
    ### implement — changed
    - correction 1: `settleSubagent` waits for `SessionProjector.handleSentOutputs()` of the parent before the last updates of the child. The order in the child stream is now: outgoing view, link, final reply, last `idle`.
    - correction 2: `SubagentAnnouncer.settle` starts the settlement of a run after the settlements in progress of the runs that it started. Else the parent could retire a nested child that still waits.
    - correction 3: `registerSession` lets the projector read the events of a child only after the parent link and the entry. `SessionProjector.attach(_:)` had no more caller in Sources and is removed.
    - RED: `SubagentHeldRootTests` failed before the correction (views after the last `idle`, or lost). The test of the settlement order failed with that order removed. `theProjectorReadsTheFirstOutputAfterTheParentLink` failed before correction 3 (3 of 100 registrations had no route).
    - new tests: `SubagentHeldRootTests` (order, cancel of the root, cancel of the child, close of the root), `SentOutputsWaitTests` (5 tests), and one test each in `SubagentAnnouncerOutputTests` and `SessionSetupNestedTests`.
    - evidence: `swift build --build-tests`: "Build complete!", zero warnings from Sources/ and Tests/. New tests: 30 repetitions, 0 failures. Filtered tests (sub agent, message, cancel, session, resume and more): 1421 tests in 236 suites, 3 runs, 0 failures, load average 42 to 75. `swift format lint -s`: no finding on a changed line.
    - open: with HEAD 7d5ea39b and no change of this card, `RestoredRunStateTests.theRootSaysIdleWithNoWorkWhenTheRedrivenRunsEnd(after: .kill)` failed one time in two runs (RestoredRunStateTests.swift:221, `last.saysNoWork && last.backgroundList.isEmpty`, load average 63). It did not fail in the runs with the change. The cause is not known.
    - next: the full `swift test`, commit, then review.
  timestamp: 2026-12-06T22:08:34.823293+00:00
- actor: claude-code
  id: 01m96smvwwzxtpayff1emgpk3v
  text: |-
    ### review — findings
    - scope: `review sha 80563fc8~1..80563fc8`, and a manual check of the waits.
    - evidence: the op gave 0 findings (14 parts attempted, 0 failed; 11 files reviewed, 2 refuted). The manual check gave 1 finding: `SubagentAnnouncement.swift:305`. A close or a shutdown of a parent that compacts waits for the compaction, because the mark waits behind it and `close()` comes later. This comes from reading the code of this package and of Router. No test ran for it.
    - The manual check found no fault in these waits: a cancel of the root or of the child, a replaced Router session, a stopped projector, and a session that closes before its `signalDone`.
    - The full `swift test` is green (3278 tests in 352 suites, 0 failures, 2 known issues on purpose; the result is from the coordinator).
    - next: write a test that closes a root session during its compaction with a live child, and correct the wait.
  timestamp: 2026-12-06T23:04:56.476720+00:00
- actor: claude-code
  id: 01m96spd4s752tvcf3p2ca4vq9
  text: |-
    ### finish iteration 1 — findings
    - implement: changed — the end of a child waits for the projector of its parent
    - test: green — full swift test, 3278 tests in 352 suites, 0 failures
    - commit: 80563fc8 (pushed)
    - review: findings — Agent/SubagentAnnouncement.swift:305 (a close can wait for a compaction of the parent)
  timestamp: 2026-12-06T23:05:46.905388+00:00
- actor: claude-code
  id: 01m96vfz2errje7dppnez016vf
  text: |-
    ### implement — changed

    The review finding is valid, and it is corrected.

    **RED.** The new suite `SubagentCompactingParentTests` holds the summarizer of the root session on a gate, with a live and announced child. Before the correction, the close, the shutdown and the cancel cases did not end. The watchdog of the run stopped them after 45 s. The normal case passed in the same run, so the setup was correct.

    **Correction (no time limit).**
    - The wait for the messages of a run is now a task of its own in the settlement (`SubagentOutlet.handleMessages`). Only this task can be cancelled, so the last updates of the child always go out.
    - `SubagentAnnouncer.stop()` cancels each of these tasks. This is for the close, the shutdown, `surface.shutdown()` and `StartedSessionParts.stop()`, which all wait for the settlements.
    - A cancelled run, and `hurryEnd(of:)` from `noteCancelledWork(of:)`, cancel the task for a `session/cancel` of the root or the child.
    - `SessionProjector.handleSentOutputs()`: a cancelled wait ends at once when its session compacts. With no compaction, the mark comes promptly, and the wait keeps the order. So the views still come before the last `idle`.

    **Limit.** If a close, a shutdown or a cancel ends the wait during a compaction, a message that the projector did not get yet can have no view.

    **Tests.** Build complete, with no warning from Sources/ or Tests/. The new and the near suites: 98 tests, 30 repeats, green. The wide filter: 1447 tests, green. The format check of the changed lines is clean. The full `swift test` was not run on this correction: the check mark above is from the first round, and the test step must run it again.
  timestamp: 2026-12-06T23:37:13.038444+00:00
position_column: doing
position_ordinal: 8b80
title: The views of a `send caller` message can come after the idle of the child, or not at all
---
## What
Found during ^44fgf1t, from reading the code only. No test shows it yet. The details are in the comments of ^44fgf1t.

The outgoing view and the link (`recipientMessageId`) of a `send caller` message reach the stream of the child only when the root session handles the message. The end of the child does not wait for that. With a slow root session, these views can come after the `idle` of the child, or they can be lost.

## Work
- [x] Write a test that holds the root session until the child ended, and then looks at the child stream. Use a gate, not a time.
- [x] If the test shows the fault, correct the agent: the outgoing view and the link come before the last `idle` of the child.
- [x] If the fault is not possible, write the reason on this card and keep the test. (Not applicable: the test shows the fault.)
- [x] The full `swift test` is green. #bug

## Review Findings (2026-12-06 17:03)

> Scope: `review sha 80563fc8~1..80563fc8`. The op gave 0 findings. The item below is from the manual check of the waits that the coordinator asked for. It comes from reading the code. No test shows it yet.

- [x] `Sources/FoundationModelsACPAgent/Agent/SubagentAnnouncement.swift:305` (manual check of the waits) — The close or the shutdown of a parent can wait for the compaction of the parent, and only a later step of the same close cancels that compaction. `handleSentOutputs()` sends `session.cancel(MailID())` (`SessionProjector.swift:328`) and waits for its `signalDone`. Router runs the signals of a session one at a time, so this signal waits behind a compaction that runs. `tearDownSession` calls `stopAgentRuns` (`SessionLifecycle.swift:381`), which waits for each settlement (`SubagentAnnouncer.swift:815`), before it calls `entry.session.close()` (`SessionLifecycle.swift:393`). Only `close()` cancels a compaction. Thus a close with a live, announced child waits for the full summarizer call. A compaction that applies its summary also waits until no submission is open. A shutdown does not cancel the open submission before `close()`, so when that submission waits for a person, the shutdown has no bound. Before this change, the settlement sent no signal to the Router session and did not have this wait. Let the wait end when the teardown of the parent starts, or use a mark that does not wait behind a compaction. Add a test: close and shut down a root session that compacts while a child is live.
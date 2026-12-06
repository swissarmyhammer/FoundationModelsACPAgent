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
position_column: doing
position_ordinal: '8180'
title: The views of a `send caller` message can come after the idle of the child, or not at all
---
## What
Found during ^44fgf1t, from reading the code only. No test shows it yet. The details are in the comments of ^44fgf1t.

The outgoing view and the link (`recipientMessageId`) of a `send caller` message reach the stream of the child only when the root session handles the message. The end of the child does not wait for that. With a slow root session, these views can come after the `idle` of the child, or they can be lost.

## Work
- [x] Write a test that holds the root session until the child ended, and then looks at the child stream. Use a gate, not a time.
- [x] If the test shows the fault, correct the agent: the outgoing view and the link come before the last `idle` of the child.
- [x] If the fault is not possible, write the reason on this card and keep the test. (Not applicable: the test shows the fault.)
- [ ] The full `swift test` is green. #bug
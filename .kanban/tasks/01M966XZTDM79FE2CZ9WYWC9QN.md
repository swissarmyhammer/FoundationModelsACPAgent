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
position_column: doing
position_ordinal: '8180'
title: The views of a `send caller` message can come after the idle of the child, or not at all
---
## What
Found during ^44fgf1t, from reading the code only. No test shows it yet. The details are in the comments of ^44fgf1t.

The outgoing view and the link (`recipientMessageId`) of a `send caller` message reach the stream of the child only when the root session handles the message. The end of the child does not wait for that. With a slow root session, these views can come after the `idle` of the child, or they can be lost.

## Work
- [ ] Write a test that holds the root session until the child ended, and then looks at the child stream. Use a gate, not a time.
- [ ] If the test shows the fault, correct the agent: the outgoing view and the link come before the last `idle` of the child.
- [ ] If the fault is not possible, write the reason on this card and keep the test.
- [ ] The full `swift test` is green. #bug
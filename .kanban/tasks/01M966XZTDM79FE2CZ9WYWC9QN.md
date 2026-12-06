---
assignees:
- claude-code
position_column: todo
position_ordinal: '9580'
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
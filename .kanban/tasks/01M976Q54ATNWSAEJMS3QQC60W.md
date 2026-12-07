---
assignees:
- claude-code
position_column: todo
position_ordinal: a380
title: The table of the sub agent messages drops no entry with no source for its limit
---
## Why
Found during ^4f67w8y (2026-12-06). `SubagentMessageProjector.tableLimit` is 1024 with no source. When the table is full, the oldest entry leaves with no signal.

## Work
- [ ] Find what a client sees when an entry leaves: a message that shows two times, a message that is lost, or nothing. Write it here.
- [ ] Remove the limit when the life of the entries can follow the life of the session or of the run. Else write the source of the number and make the loss visible.
- [ ] A test with more than 1024 messages.
- [ ] A fact, not our code: `SessionDirectoryEventFanout` of Router also drops old events. Ask the coordinator if Router has a card for it.
- [ ] The full `swift test` is green. #no-made-up-limits
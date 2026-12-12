---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9cavtbynj8a90nzxbksw8tb
  text: 'Coordinator (2026-12-08): Router gets a card: its fanout never drops an event silently; a reader that lags gets a NAMED gap event; no limit without a source. Our part (the 1024 table of `SubagentMessageProjector`) needs no answer and can start.'
  timestamp: 2026-12-09T02:42:02.238869+00:00
- actor: claude-code
  id: 01m9cawk935qckr28cet903ryw
  text: 'CORRECTION (Router, 2026-12-08): Router''s `SessionDirectoryEventFanout` does NOT drop since b468cffb (2026-12-07): `makeStream()` uses `AsyncStream(bufferingPolicy: .unbounded)`; b468cffb is in our pin 32a832ea. This card''s line was written on 2026-12-06, at an older pin. No Router card. Only our part stays: `SubagentMessageProjector.tableLimit` 1024.'
  timestamp: 2026-12-09T02:42:27.747315+00:00
position_column: done
position_ordinal: ffffffff9680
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
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv8f3z1evbggjfhgh3my8a
  text: 'TRIAGE 2026-12-10: READY — its dependency ^42v3rrv is done (a8047616, 39006bf0 on main). The measurement only reads the recorded sessions of this Mac, and no commit names ^fzesm5t. Following the coordinator''s order, put the measured value in CatalogContext after watcher/one merges, because there the 6 s goes to the required inlineSettleGrace (e6d43920).'
  timestamp: 2026-12-10T11:26:17.215595+00:00
- actor: claude-code
  id: 01m9fvzkqf4d8f870wm70dmn05
  text: 'Measurement attempt 2026-12-10 (lane G, read only; method and script: scratchpad/settle-measurement.md, settle.py): NO real recorded session on this Mac has a background-capable call. The 80 registered projects point at deleted bench/scratchpad folders; the only real transcripts are 34 one-turn kanban scratch sessions (no tool call) and 8 Testudo app sessions in iCloud (~/Library/Mobile Documents/iCloud~testudo~app/…/.testudo/transcripts) that are only iCloud placeholders (the container is in needs-sync). The 6 s stays a design value with no measurement. To measure: (a) the user lets the iCloud Testudo sessions download (brctl download / open in Finder), then rerun settle.py; or (b) keep the transcripts of a bench run (bench/preds.NAME.transcripts/). Fixtures (not evidence): 31 start-agent calls median 1.5 s, p90 5.2 s; 3 runCode calls < 0.05 s.'
  timestamp: 2026-12-10T11:38:55.599914+00:00
- actor: wballard
  id: 01m9nh4mms5wv1rad3aqssqcjt
  text: 'Obsolete: decided 2026-12-12 (option c): no measurement and no download of iCloud sessions; the settle grace is removed (Multitool lane removes it and needs no number).'
  timestamp: 2026-12-12T16:24:52.633735+00:00
depends_on:
- 01M9EF2J449RKVJ24SS42V3RRV
position_column: done
position_ordinal: ffffffffffa780
title: 'Measure the settle period: how long inline-settling calls take in the recorded sessions'
---
AFTER the settings security fixes and the joined watcher/one set (coordinator's order, 2026-12-09). The 6 s settle grace (Extras c18a9aa, 2026-10-08) has a design source but no measurement. Measure, from the recorded sessions of this Mac (read only), the duration of the calls that settle inline: `start agent`, runCode, the shell. Report the share that ends inside 1, 2, 4, 6 and 8 s (per call kind and overall, with the session count). Then state CatalogContext's settle grace as a measured value with that measurement in its doc, or replace it with the event design of Extras' later card. Until then: 6 s, with the doc naming c18a9aa as the source of the design and saying in plain words that the number has no measurement.
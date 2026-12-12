---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9csr555x8j3wfcw087hq6ma
  text: 'Rules (2026-12-09): the serial loop is NOT on Rules main: 0dfc0c7 (^r72kyz1) makes Registry/FolderWatch.swift:47 ONE `watch(folders:)` call. At Rules 7eda8b9 (lane hc9q8th''s pin): `registry.load()` makes 1 start for all user folders, once per registry (only the first load; it waits, so a change after load gives a batch); `ruleBook(for:)` makes 1 start in the BACKGROUND. The measured loop came from our main''s older Rules pin (ad46bd2). So this card is about OUR session/new watch calls only; measure at Rules ≥ 7eda8b9 + FolderWatch f3a6b46. Rules offers (~1 h) a `registry.load()` that waits for no start; NOT asked (its wait keeps the "change after load" batch).'
  timestamp: 2026-12-09T07:02:10.853027+00:00
- actor: claude-code
  id: 01m9csrkdzf67jkd9gvc56qx0m
  text: 'CORRECTION (Rules): ad46bd2 CONTAINS 0dfc0c7 (one `watch(folders:)` call at Registry/FolderWatch.swift:47). So our main''s Rules pin has no serial loop; the 2 starts in the ruleBook stage are the 2 by design (1 in registry.load(), which waits; 1 per rule book, background). FolderWatch''s reading of a loop there was wrong. The rest (5–7 starts) are on OUR session/new path: this card.'
  timestamp: 2026-12-09T07:02:25.471043+00:00
position_column: done
position_ordinal: ffffffffa880
title: 'session/new adds its folder watches one at a time: each waits for its own stream start'
---
FolderWatch's reading (2026-12-09) of Kanban's stub-start measure: 7–9 FSEventStreamStart per stub agent start (80–283 ms each on m3u1, up to 1.75 s). FolderWatch f3a6b46 joins adds that arrive DURING a start into one next start, but our callers add SERIALLY (each `await watch(folder)` waits for its start before the next add exists). Two are in Rules (registry.load(), Rules Registry/FolderWatch.swift:53; asked of Rules). The rest are on OUR session/new path.
WORK: list every `watch(` / `watch(folders:` call on the session/new path (use the `start.stage` spans and a stamp of each watch call in one filtered run, with FolderWatch f3a6b46), then collect the folders of each part into ONE `watch(folders:)` call, or start them in a task group so they share one start. Expected: 1–2 stream starts per session start. Test: a counting fake FolderWatcher (or FolderEventService) shows the number of stream starts for one session/new. #performance
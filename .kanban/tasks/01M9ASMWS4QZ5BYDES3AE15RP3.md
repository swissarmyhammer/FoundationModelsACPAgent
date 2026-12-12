---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9aspak6xb6hdh2hwr8g3qm3
  text: 'Multitool accepted (2026-12-08): the public compose function for the doctor (no session, no model; schema or rows: error for a failed composition, info per group with name/scope/owner, warning for a left-out group) is on its M4 card 01M9ASAKJT6C9PPQZWJZ64F24G; the composer uses the same path. The wire change (`endpoint` optional for one step, one list entry with `groups`) goes to FoundationModelsACP through the coordinator; Multitool gives name/scope/owner per group from M2. The snapshots and mcpServers group factories take the host''s store (Multitool step-3 card 01M9ASBPMC6CKEK9GSXRVD4668): see TS5 ^eb385cf. One subscription with `<group>Changed`; a connection close cancels it through the composer.'
  timestamp: 2026-12-08T12:22:42.022290+00:00
- actor: claude-code
  id: 01m9b9frjaw621ke6ea4m4wn16
  text: 'Multitool main 03947284 (needs Extras 5779b00+): the composer `ComposedGraphQLSchema(groups:)` and `GraphQLCompositionError` compose ONE schema from the groups'' static SDL with no session — the doctor''s path for this task. Group root fields are nullable. No API change. The gate pre-pass and the `sah` endpoint come next.'
  timestamp: 2026-12-08T16:58:44.170766+00:00
- actor: claude-code
  id: 01m9bjqr8eykyeswmgwvcehwyk
  text: 'Extras: `GraphQLCatalogGroup.owner: String` is on Extras main since 182e340 (in 376065e+; main now 9388d38): an init parameter after `name`, default "", and the group check gives a diagnostic for an empty owner. NOT in 99f06b8 (lane K''s pin): it comes at the next Extras pin after lane K. Our groups (profiles, settings) must give `owner: "FoundationModelsACPAgent"` when TS2/TS3 build them.'
  timestamp: 2026-12-08T19:40:23.182280+00:00
- actor: claude-code
  id: 01m9bzxbk21gj5me8dnrp992kw
  text: 'Rules main abd76bd: a failed folder watch of a rule book is now the WARNING diagnostic `FOLDER_WATCH_FAILED` for each folder of the book (folder in `path` and in the text), in the book diagnostics and the rules endpoint `diagnostics`; `ruleBook(for:)` no longer throws for it. Our `FolderWatchDoctor` (lane C) shows only the REGISTRY''s failed watch: add the books'' `FOLDER_WATCH_FAILED` (for the open sessions) to the doctor rows, or point the doctor at the rules endpoint diagnostics.'
  timestamp: 2026-12-08T23:30:38.306727+00:00
- actor: claude-code
  id: 01m9dcsg6rc6d28m3zfmr4cqb7
  text: 'SPLIT (2026-12-09): Part A (a composition doctor) is NOT ours to write: Multitool 8e4c768b gives `ComposedGraphQLDoctor` (shared code first): card m5pr2v5 wires it. Part B (Rules'' helper, help/ae15rp3): FolderWatchDoctor gives the rule books'' FOLDER_WATCH_FAILED diagnostics (Rules abd76bd: warning, folder in `path`) from an input list. Part C (our lane after z45pcx5): DoctorCommand gives the doctor the groups from CatalogMounts and the books'' diagnostics.'
  timestamp: 2026-12-09T12:34:57.880964+00:00
- actor: claude-code
  id: 01m9dde4mm57yt5hj5j16apztj
  text: 'PART B MERGED: main eebda867 (Rules'' helper): `FolderWatchDoctor(failedWatches:ruleBookDiagnostics:)` (new input, default []): each FOLDER_WATCH_FAILED diagnostic gives one warning row `ruleBookWatchName` ("the watch of the rule folders of a session") with the folder in the text; two sessions on one folder give one row; 7 tests. The other rows (duplicateGroup, typeClash, a group whose SDL fails, scope/owner per group) are Multitool''s ComposedGraphQLDoctor (card m5pr2v5). OPEN: Part C (DoctorCommand passes the books'' diagnostics and the groups) in our lane after z45pcx5.'
  timestamp: 2026-12-09T12:46:14.164673+00:00
- actor: claude-code
  id: 01m9fv9mvny733yypxkajhxgcp
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — Part B on main eebda867 (FolderWatchDoctor ruleBookDiagnostics); Part A (Multitool ComposedGraphQLDoctor wired as GraphQLGroupsDoctor) and Part C (DoctorCommand gives the groups and the books'' diagnostics of --cwd) only on watcher/one: 0fc03065, 1aa70fd0, ff43a5af (merged by abd2ad29).'
  timestamp: 2026-12-10T11:26:55.861973+00:00
- actor: wballard
  id: 01m9n26zatz00pcxzy505mfyw6
  text: The doctor shows one row per group of the one sah endpoint, an error row on a clash, a warning per left-out group. Commit 1aa70fd0; tests GraphQLGroupsDoctorTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:00.474357+00:00
position_column: done
position_ordinal: ffffffffef80
title: 'TS6: the doctor rows of the one endpoint'
---
Part of ^xbwvetq. Needs step 2. Design in TS1. A doctor row for the build of the one schema: `duplicateGroup`, `typeClash(type:groups:)`, a group whose static SDL fails, each group with its scope and owner. Severity and category: proposal error for a schema that does not build, warning for one group left out. #tool-surface #doctor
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
position_column: todo
position_ordinal: cf80
title: 'TS6: the doctor rows of the one endpoint'
---
Part of ^xbwvetq. Needs step 2. Design in TS1. A doctor row for the build of the one schema: `duplicateGroup`, `typeClash(type:groups:)`, a group whose static SDL fails, each group with its scope and owner. Severity and category: proposal error for a schema that does not build, warning for one group left out. #tool-surface #doctor
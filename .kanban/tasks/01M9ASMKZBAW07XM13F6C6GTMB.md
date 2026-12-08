---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9avhfea5ptzxbjt9tavmcnk
  text: 'Extras check of the profiles SDL (step-3 rows): `cwd` optional on list, show and diagnostics; `profiles` gets `filter` (lane H); add `searchProfiles(query!, filter, first, after)`; `saveProfile(name, profile, layer, cwd)` stays a non-standard field (contract rule 3), its description points to add/update.'
  timestamp: 2026-12-08T12:55:00.298619+00:00
- actor: claude-code
  id: 01m9az8fj5ktdvrdaqpjt3qbyh
  text: 'RELEASED (coordinator 2026-12-08), AFTER lane H is merged: the ADDITIVE part of step 3 only: give the groups `profiles` (this task) and `settings` (^n4dje4q). Extras b801a92: `GraphQLCatalogGroup`, `GraphQLCatalogGroupProviding`, `with(endpoint:)`; pilot: Marketplaces 8c23274. `settings` is not in the standard form: send Extras (foundationmodelsextras-4c) and the coordinator what does not fit. The rest of step 3 (exposure, marks, renames, test move) stays HELD.'
  timestamp: 2026-12-08T13:59:59.813242+00:00
- actor: claude-code
  id: 01m9b00spqkr30txmcam3ced5z
  text: 'ACCEPTED (coordinator, L1): `profileNotes` gets a standard page (first/after, default `ListPaging.defaultSize`). `models` stays an array as a stated exception, reason "the size comes from code, not from stored data".'
  timestamp: 2026-12-08T14:13:16.631670+00:00
- actor: claude-code
  id: 01m9b9bkhwfqf2tp621w12vyye
  text: 'Registry main d13c18c: e747f4b `searchPage(query:filter:first:after:list:...) -> Page<SearchHit<Item>>` is the one form of the standard `search` field (needs Extras c92d66f+): use it for `searchProfiles` (and the settings `search`, TS3 ^n4dje4q). c4c2a82 removed search(intent:limit:), Match, Match.score/signals: no caller of ours (Ranker''s SelectionTier.search(intent:limit:) in our tests stays).'
  timestamp: 2026-12-08T16:56:27.964754+00:00
position_column: todo
position_ordinal: cb80
title: 'TS2: give the `profiles` group (the models endpoint) with GraphQL-only exposure'
---
Part of ^xbwvetq. Needs step 1 (Extras `GraphQLCatalogGroup`, `GraphQLCatalogGroupProviding`, `exposure`) and the release of step 3. The `models` endpoint (`Models/ModelsGraph*.swift`) gives the group `profiles` (nouns profile, model; scope server; static SDL; standard-name map; marks; descriptions). Each operation of `ModelsToolOperations.swift` states `exposure: .graphQL`. Mutations get `GraphQLFieldMark.parentOnly` (today the models tool refuses a change from a child run; the mark takes its place). Rename `EmptyTrashInput` to `EmptyTrash<Nouns>Input` if the endpoint has it. The catalog test (`ModelsConformanceTests`) moves to the group check. The endpoint resolvers and goldens stay. #tool-surface
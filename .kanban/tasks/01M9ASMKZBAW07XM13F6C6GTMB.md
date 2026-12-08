---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9avhfea5ptzxbjt9tavmcnk
  text: 'Extras check of the profiles SDL (step-3 rows): `cwd` optional on list, show and diagnostics; `profiles` gets `filter` (lane H); add `searchProfiles(query!, filter, first, after)`; `saveProfile(name, profile, layer, cwd)` stays a non-standard field (contract rule 3), its description points to add/update.'
  timestamp: 2026-12-08T12:55:00.298619+00:00
position_column: todo
position_ordinal: cb80
title: 'TS2: give the `profiles` group (the models endpoint) with GraphQL-only exposure'
---
Part of ^xbwvetq. Needs step 1 (Extras `GraphQLCatalogGroup`, `GraphQLCatalogGroupProviding`, `exposure`) and the release of step 3. The `models` endpoint (`Models/ModelsGraph*.swift`) gives the group `profiles` (nouns profile, model; scope server; static SDL; standard-name map; marks; descriptions). Each operation of `ModelsToolOperations.swift` states `exposure: .graphQL`. Mutations get `GraphQLFieldMark.parentOnly` (today the models tool refuses a change from a child run; the mark takes its place). Rename `EmptyTrashInput` to `EmptyTrash<Nouns>Input` if the endpoint has it. The catalog test (`ModelsConformanceTests`) moves to the group check. The endpoint resolvers and goldens stay. #tool-surface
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
- actor: claude-code
  id: 01m9e0vvq71ycj201jzq455tme
  text: 'Lead''s decision (2026-12-09, from the step-4 work, card 5ja8jya): NOT every models op is `.graphQL`: the three MODEL READS (`list profiles`, `show profile`, `list models`) stay `.both` (a model reads the profiles and models it may choose; the same as Skills'' and Agents'' reads; a standard field of the coming `profiles` group). The person''s management ops (`add profile`, `edit profile`, `remove profile`) and `list diagnostics` become `.graphQL` IN THIS CARD, when the `profiles` group is in `sah` (until then they stay `.both`, so a model is never cut off). Also here: the test that a model call of a GraphQL-only models op gets Extras'' corrective for the group `profiles`, and the group check (GraphQLCatalogGroupConformance) of the models group; our marks must name the tool''s `edit profile` (not `update profile`) and give the read fields their operation.'
  timestamp: 2026-12-09T18:25:46.727898+00:00
- actor: claude-code
  id: 01m9e1e7s58cnra7686q8d3w5j
  text: |-
    From ^5ja8jya (Extras step 4, the lead's decision 2026-12-09): each models operation is `.both` until this card gives the `profiles` group in `sah`. Then `add profile`, `edit profile`, `remove profile` and `list diagnostics` become `.graphQL`; `list profiles`, `show profile` and `list models` stay `.both`. The header comment of `ModelsToolOperations.swift` says so.

    This card then also does:
    1. In `ModelsToolTests`, change `theModelViewHasEachOperation` to expect only `list profiles`, `show profile`, `list models`.
    2. Add the corrective test below (it was red against `.both`, in branch step4/exposure before the decision):

    ```swift
      /// A model call of an operation that is in GraphQL only gets the corrective
      /// of Extras, which names the group `profiles` and the `graphql` tool, and
      /// changes no file.
      @Test(arguments: [
        ("add profile", "new"), ("edit profile", "custom"), ("remove profile", "custom"),
        ("list diagnostics", nil),
      ])
      func aModelCallOfAGraphQLOnlyOperationGetsTheCorrective(operation: String, id: String?)
        async throws
      {
        let catalog = try Self.catalog("graphql-only")
        var payload = ["op": operation]
        payload["id"] = id
        let json = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)

        let text = try await Self.tool(over: catalog).call(arguments: GeneratedContent(json: json))

        #expect(
          text
            == OperationError.graphQLOnlyOperation(
              opString: operation, group: ModelsNouns.profile.plural
            ).description)
        #expect(try catalog.userText() == ModelsGraphProfileCatalogTests.fileText)
      }
    ```
    Note: `list diagnostics` has the noun `diagnostics`, so with no `graphQLGroup` on the OperationTool the corrective names the group `diagnostics`, not `profiles`. Give `graphQLGroup: "profiles"` to the OperationTool of `ModelsTool`.
    3. Move the tests of the changes and of diagnostics to the host path (`operationTool.perform`), the path of the GraphQL field: `ModelsToolTests` (the change section, the `list diagnostics` read), `ModelsConformanceTests` (add, edit, remove, diagnostics), `ModelsGraphTests.aSessionHasTheModelsToolAndTheEndpointOfTheAgent` (its `add profile` call).
    4. The old shape test `ModelsConformanceTests.theToolAndTheEndpointHaveTheShapeOfTheContract` was deleted in ^5ja8jya (Extras removed `GraphQLCatalogConformance.problems(tool:endpoint:...)`). Add `GraphQLCatalogGroupConformance.problems(group:tool:noun:columns:...)` for the `profiles` group: columns `[.layer, .diagnostics, .content]`. The old test also stated `cwd` as one-sided (only the endpoint has it).
  timestamp: 2026-12-09T18:35:48.901984+00:00
- actor: claude-code
  id: 01m9eayq4jdyep62swbt2ap131
  text: 'Extras'' new group-check problem (branch `field-view-fields` d40bd70, card ^ewcqmbs; not on main yet): an operation of the field view (`.graphQL`/`.both`) that NO field of the group runs (no stated mark, no derived mark, no standard field) is a problem. When this card builds the `profiles` group, run the group check with it and send Extras the problems (or "none").'
  timestamp: 2026-12-09T21:22:06.098867+00:00
- actor: claude-code
  id: 01m9fvaz48zraq5sype00fygn2
  text: 'TRIAGE 2026-12-10: READY — released by the coordinator after lane H (2026-12-08), and the Extras group API (`GraphQLCatalogGroup`, `GraphQLCatalogGroupProviding`) is already used by our CatalogMounts.swift. Not done: the models endpoint gives no `profiles` group, and each operation of Models/ModelsToolOperations.swift is still `exposure: .both` (lines 30-369 on origin/main b1f2493c). The 2026-12-09 comment lists the exact test changes. Medium to large.'
  timestamp: 2026-12-10T11:27:39.144226+00:00
- actor: wballard
  id: 01m9n27vbq25w9xe6qbtmgdsfk
  text: 'OBSOLETE by step 5: the profiles group is in the one sah endpoint (96ab9058); parentOnly marks replace the child-run refusal; the models tool is no longer in the session registry. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.'
  timestamp: 2026-12-12T12:04:29.175492+00:00
position_column: done
position_ordinal: fffffffffc80
title: 'TS2: give the `profiles` group (the models endpoint) with GraphQL-only exposure'
---
Part of ^xbwvetq. Needs step 1 (Extras `GraphQLCatalogGroup`, `GraphQLCatalogGroupProviding`, `exposure`) and the release of step 3. The `models` endpoint (`Models/ModelsGraph*.swift`) gives the group `profiles` (nouns profile, model; scope server; static SDL; standard-name map; marks; descriptions). Each operation of `ModelsToolOperations.swift` states `exposure: .graphQL`. Mutations get `GraphQLFieldMark.parentOnly` (today the models tool refuses a change from a child run; the mark takes its place). Rename `EmptyTrashInput` to `EmptyTrash<Nouns>Input` if the endpoint has it. The catalog test (`ModelsConformanceTests`) moves to the group check. The endpoint resolvers and goldens stay. #tool-surface
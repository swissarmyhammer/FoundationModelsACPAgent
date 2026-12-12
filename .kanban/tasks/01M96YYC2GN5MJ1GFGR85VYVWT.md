---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9702bak0s3hgetexv666mwj
  text: |-
    The hold ends (coordinator, 2026-12-06). This is now ONE common move, together with the folder store of ^jwb3qxw.

    **Targets:** Multitool 73c22ce3 or later (the text of `id` is true for each operation), Extras 39db949, Router e678ef3d or later, Marketplaces b00c007 or the later commit with `layers(...)` and `updateAutomatically()`, FoundationModelsACP cfd3791, and the registry at 6514a953. Nobody built our package against them.

    **Limits of the versions**
    - Extras e19286f or later does not compile with Router 7d6f637a. The two move together.
    - The newest Skills (2081d83), Agents (732f4c4) and Rules (981eafd) need the registry `main` (8820f49), so they do not build with 6514a953. These three stay at our present pins, if they build with the new Extras. A proof build of this runs now in a scratch clone. If an old pin does not build, the coordinator chooses with the user.
    - FoundationModelsACP cfd3791 needs a corrected FoundationModelsACPClient.

    **Multitool, sessions endpoint version "2" (9d25f5f1)**
    - [ ] Codes: NOT_FOUND, INVALID_SESSION, INVALID_QUERY and EXTERNAL_CLIENT_READ_ONLY in place of the old ones. A wrong `folder:` token gives INVALID_QUERY. The tool text starts with the code. Read the old names in the diff of Multitool, and search our sources, tests and docs for each of them.
    - [ ] The feed has the names `changes`, `sessionChanges` and `sessionsChanges`, and `since` for `after`.
    - [ ] A wrong cursor of a search is still SEARCH_FAILED, because the port of our searcher has no error for it. Give a typed error when Multitool has the case, so it becomes INVALID_CURSOR.
  timestamp: 2026-12-07T00:57:09.715039+00:00
- actor: claude-code
  id: 01m988b8f1qzr5ncypqbfnjmv6
  text: |-
    ### implement — changed
    - evidence: commit 2f44b617 on the branch jwb3qxw-marketplaces-tool, on c8ec3a05. Not pushed. The 8 places of `limit: .max` are now `limit: nil`: 5 in Sources and 3 in Tests. Pins: Extras 39db949, Router e82be3df, Multitool 73c22ce3, Marketplaces dbc5330.
    - tests: the full `swift test` of the head 1310adb9 passed with 3375 tests, 0 failures and 0 warnings. The sessions endpoint version 2 needs no change of our tests.
    - schema: the fused text of `id` in the `sessions` tool is true for each operation, also `pin session` and `fork session`.
    - still open: Multitool 73c22ce3 has no `ConnectFailureReason`, so the item of `Tools/MCPComposition.swift` is not done. It needs a newer Multitool pin.
    - next: review.
  timestamp: 2026-12-07T12:41:04.737034+00:00
- actor: claude-code
  id: 01m988c1wbs0hd92703vejvd7k
  text: |-
    ### test — green
    - evidence: one full `swift test` of 1310adb9, which includes 2f44b617, with the watcher: 3375 tests in 363 suites, 0 failures, 0 stops, 2 planned known issues. The build gives 0 warnings. Log: /private/tmp/claude-501/s/005059072056/scratchpad/fld-full.log.
    - commit: 2f44b617 is on main (the coordinator pushed it).
    - still open: the `ConnectFailureReason` item needs a newer Multitool pin.
    - next: review.
  timestamp: 2026-12-07T12:41:30.763292+00:00
- actor: claude-code
  id: 01m9fvag8grkf5y1xhm5z0pyfr
  text: 'TRIAGE 2026-12-10: DONE — 2f44b617 on origin/main (the 8 `limit: .max` became `limit: nil`), with the common move 1310adb9. The one open item (use `ConnectFailureReason` of `backoffExhausted` in `Tools/MCPComposition.swift`) is the same work as ^9pg6dpr (the MCP connect uses the new cancel and fault rules of Multitool), which stays open for it.'
  timestamp: 2026-12-10T11:27:23.920869+00:00
position_column: done
position_ordinal: ffffffffb280
title: Move the Extras and Multitool pins together after the text correction of Multitool
---
## Why
Extras 9c32a85 or later, with the Multitool of 2026-12-06, gives the `id` parameter of the `sessions` tool a false text ("With no id, you get the list of the sessions"). A model can then pin or fork its own session by mistake. Thus the two packages move together.

## Waits for
The commit id of the text correction of Multitool. The coordinator sends it. Before that, the newest allowed Extras is d66db41.

## Work
- [ ] Extras e19286f or later: `SessionQuery.limit` is `Int?`, and nil gives each match. Change each `limit: .max` to nil, because a very large number is only another number. The old form still compiles, so the compiler does not find them. The places at 7f5304ac:
  - `Catalog/BoardContentCatalog.swift:350`
  - `Catalog/LibraryContentCatalog.swift:199`
  - `Catalog/SessionContentCatalog.swift:120`
  - `Import/ExternalSessionContinuations.swift:51`
  - `Search/AgentTranscriptSearcher.swift:54`
  - Tests: `AgentSessionImporterTests.swift:767`, `SessionImportTests.swift:156` and `:168`
- [ ] Multitool: `backoffExhausted` gets the last value `reason: ConnectFailureReason`, and a cancelled connect throws `CancellationError` (branch 21adc4f9; the coordinator sends the id). Use the type where it replaces our own code in `Tools/MCPComposition.swift`.
- [ ] Read the fused schema of the `sessions` tool after the move. The text of `id` must be true for each operation, also for `pin session` and `fork session`.
- [ ] The registry stays at 6514a953, if ^zjbkcwk is not done in the same move.
- [ ] The full `swift test` is green, with zero warnings.
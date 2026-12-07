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
position_column: todo
position_ordinal: 9c80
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
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m989xpkp74pxgem2cbv2armq
  text: |-
    The audit of the coordinator (2026-12-07, at 1310adb9; copy of the report: /private/tmp/claude-501/s/005059072056/scratchpad/audit-pagination.md). 9 rows of ours, none in the target form. The target form: pages of 10; tool `limit` and `cursor`; endpoint `first` (default 10) and `after`; a `<Noun>Page` with `items` and `nextCursor`; the cursor form of Extras (its id comes). "find needs to be a universal alias for search" on each noun.
    - `models`: `Query.profiles(cwd:)`, tool `list profiles`, `show profile` with no id: each item, plain list. `Models/ModelsGraph.swift:243,426`; `Models/ModelsToolOperations.swift:18-28,45-47`.
    - `models`: `Query.models`, tool `list models`: each item. `ModelsGraph.swift:236,448`; `ModelsToolOperations.swift:54-64`.
    - `models`: `Query.diagnostics`, tool `list diagnostics`: each item. `ModelsGraph.swift:447`; `ModelsGraphDiagnostics.swift:113`; `ModelsToolOperations.swift:69-79`.
    - `models`: `Query.profileNotes(cwd:)`: goes away (card of the profile operations).
    - `settings`: `Query.sections` (a fixed list in the code) and `Query.problems(cwd:)`: each item. `Settings/SettingsGraphSchema.swift:402,773` and `:431,782`.
    - ACP `session/list`: 100 always, `cursor` only, keyset (`updatedAt` in ms and the id). It is ACP, not our catalog form: ask the coordinator if it changes.
    - The transcript search index and the external session index: back ends of the Multitool lists; the caller gives the count; the external cursor is a place number (01M977BB card).
    The audit of the verbs (`audit-verbs-graphql.md`): `models` and `settings`, 8 operations, 0 MISSING, 0 DIFFERENT.
  timestamp: 2026-12-07T13:08:37.622111+00:00
- actor: claude-code
  id: 01m98nvsvwvxp3h1t7yd1dw1hz
  text: |-
    Two facts from the coordinator (2026-12-07, from Extras), for this card:
    1. Extras pushes a page form for `list diagnostics`. `Models/ModelsGraphDiagnostics.swift:128` has its own `diagnostics(cwd:)` field that gives `[CatalogDiagnostic]`. It must give `DiagnosticPage!` with `first` and `after` (use `CatalogDiagnostic.page(of:request:)` of Extras). The golden `Tests/Fixtures/models.graphql:272` and the tests that read `{ diagnostics { … } }` change (`ModelsToolTests.swift:217`, `ModelsConformanceTests.swift:44` and others).
    2. `TranscriptStore.maximumPageSize = 100` (`TranscriptStore.swift:60`, `:224`) is a clamp. The user decided: a page size has the default 10 and NO maximum. Remove the clamp.
  timestamp: 2026-12-07T16:37:18.332232+00:00
- actor: claude-code
  id: 01m9fvb1ghvh1pxgrfkm94nhh9
  text: 'TRIAGE 2026-12-10: READY — part is on origin/main: dcaaf8ed (models `profiles`/`diagnostics` are pages with first/after, the tool takes limit/cursor), a9282f06 (the external sessions keyset page), 533052fb (the search page), and `TranscriptStore.maximumPageSize` is gone. Still a plain list: settings `Query.sections` (`Settings/SettingsGraphSchema.swift:510`) and `Query.problems` (`:534-547`, its arguments are only `cwd`); check `Query.models` and the ACP `session/list` question of the audit. Size: medium. TS3 ^n4dje4q (the settings group) may take the settings rows.'
  timestamp: 2026-12-10T11:27:41.585306+00:00
position_column: todo
position_ordinal: aa80
title: Each list and search gives pages of 10 with a stable cursor
---
## Why
A decision of the user (2026-12-07, through the coordinator): "these gets should all be in nice normal pages of 10 with a cursor, like the whole universe works". It is in the contract (TestudoApp 83eb5bfb, the search section).

## The rule
- A list and a search give pages of 10 items with a cursor. The source of the number 10 is this decision.
- In a tool, `limit` is optional and its default is 10. The result has `nextCursor` when more items exist.
- In an endpoint, `first` is optional and its default is 10.
- A caller can give another count.
- No operation gives "each item" or "what fits the budget" when it has no `limit`.
- A cursor is stable: the order value and the id of the last item, not a place number (see 01M977BB9JBD2V4F6WNQGQQN2M, the card of the external sessions cursor, if that is its id).
- An internal Swift query that reads all items for our own work is not a page, and it does not change. `ExternalSessionPaging` with `limit: nil` stays.

## When
After the common move (^85vyvwt). Parts that belong to Multitool or Extras come with their ids.

## Work
- [ ] First make the list of each operation of ours that gives a list to a model or a client, with its default today: `models`, `profiles`, the settings lists, the external sessions, the session search, and each other one. Send it to the coordinator.
- [ ] Each one gets the rule. A test for each: the default page has 10 items, `nextCursor` gives the next page, and the last page has no `nextCursor`.
- [ ] Update the README and the descriptions of the tools and endpoints.
- [ ] The full `swift test` is green.
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m96yrr6rvtx6xpgm0p303m54
  text: |-
    Answer of FoundationModelsACP (coordinator, 2026-12-06): only two entries have no wire id: an unknown session update, and a plan update with unknown content and no `planId`. A `.userMessage` and a `.sessionMessage` always have a wire id. So no date loses its key, and the item about `EntryDateRecord` needs no other solution.
    In the code, do not use `!`. When `searchHitID` is nil for such an entry, record a fault that names the entry by its kind and position, with no content of the message. Then a later change of that rule is not silent. Test this path.
  timestamp: 2026-12-07T00:34:26.648212+00:00
position_column: todo
position_ordinal: 9b80
title: Move the FoundationModelsACP pin to 1a0aa1c or later
---
## Why
Our pin is ff5a26ac. `read session` (^rsq4fbr) and the `checkId` of a rule denial (^rvkztte) need a newer one. The facts come from the coordinator (2026-12-06). That session did not build our package against it.

## Waits for
- ^cajqphe on `main`.
- The search item change (FoundationModelsACP 501af55) must not be in the commit that we take. It comes later with ^zjbkcwk.

## Changes that break the build
- [ ] `SessionEntry.ID.searchHitID` is `String?`: an entry with no wire id has no text id, and `SessionEntry.ID(searchHitID: "position:7")` gives nil. `Agent/EntryDateRecord.swift:72` and `Search/TranscriptSearchItem.swift:281` must unwrap it. Tests also use it: `TranscriptSearchItemTests.swift:150`, `TranscriptSearchReadableSnippetTests.swift:161` and `TranscriptSearchTests.swift:553`.

## Changes that compile and can be wrong
- [ ] `SessionEntry.ID` has no `description` of its own now. A text such as `"\(id)"` still compiles and gives another text. Look for each interpolation, `String(describing:)` and log of an entry id, and use `searchHitID`.
- [ ] `EntryDateRecord` keeps the date of a user message by its text id. Can a user message or a session message have no wire id? If yes, its date has no key any more and is lost after a resume. Write a test, and find a solution before the move.
- [ ] `TranscriptSearchItem.swift:309` reads stored ids. An index from before can hold `position:<n>`. Test that such an item does not make the index fail and does not give a wrong hit.
- [ ] `TranscriptSearchCandidate.swift:85` has `?? ""`. A hit with no entry id must not look like a hit with an empty id. Look at what `SessionSearchHit` allows.

## Other changes since our pin
- The values of `SessionUpdateBufferLimits` are `Int?`, with no limit as the default (8ad82ee).
- `SessionSearchChunker.maximumToolTextLength` is removed: a large tool output gives more chunks, so the index gets larger. Measure it with one real session copy in a temporary home.
- The title of an imported tool call is the full text on one line.
- `HTTPServerTransport.maximumBodyBytes` has no default (d544d3b). We do not use this type.
- `AccumulatedTerminal.undecodableOutputCount` is new.
- `SAH.RuleDenial.checkId` is new (fa35953): do ^rvkztte in the same move. It also needs Extras d66db41. Take no newer Extras before the coordinator says so.

## Work
- [ ] The full `swift test` is green, with zero warnings. The registry stays at 6514a953.
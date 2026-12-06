---
assignees:
- claude-code
position_column: todo
position_ordinal: '9580'
title: One recorded entry can give more than one transcript update
---
## Why
Request of the coordinator (2026-12-06), for the FoundationModelsACP card ^se7nb6a (terminal bytes in a file): a terminal will give more than one update. Our code pairs `entries` with `transcriptUpdates` by `zip`, so it is correct only with exactly one update for each entry. A wrong pair is silent. This change must be on our `main` BEFORE FoundationModelsACP pushes ^se7nb6a.

## Where (31e4434b)
- `Agent/RecordedHistoryMerge.swift:39` and `:190`
- `Agent/MailDeliveryRecord.swift:237`
- `Agent/SessionForkHistory.swift:208` and `:217` (not in the request, the same pattern)

## Work
- [ ] Look for each other place that thinks one entry is one update, also with an index and not only with `zip`.
- [ ] Pair by a key that the history gives, not by the position. Read the API of FoundationModelsACP. If it gives no such key, write the exact need, and the coordinator asks that session.
- [ ] The correct result with the FoundationModelsACP of today stays the same.
- [ ] Tests: an entry with zero, one and more updates, in a merge, a fork and a mail delivery.
- [ ] The full `swift test` is green. Send the commit id to the coordinator.

## Facts for the later move to FoundationModelsACP 8ad82ee
- The values of `SessionUpdateBufferLimits` are `Int?`, with no limit as the default.
- `SessionSearchChunker.maximumToolTextLength` is removed: a large tool output gives more chunks, so our search index gets larger.
- The title of an imported tool call is the full text on one line.
- `HTTPServerTransport.maximumBodyBytes` is `Int?`, with nil as the default. Check if our HTTP server needs its own value with a named source.
- `AccumulatedTerminal.undecodableOutputCount` is new.
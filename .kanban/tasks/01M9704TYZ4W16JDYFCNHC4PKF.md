---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m971swkz3strsmxszzr04k30
  text: The card of the coordinator ^2t1ntjz ("The session search gives a page of two lists, with one cursor") has the same error for a cursor that cannot be read, that is too old, or that is of another query. Do the two cards in one step, and test the cursor of another query too.
  timestamp: 2026-12-07T01:27:29.663118+00:00
- actor: claude-code
  id: 01m9fvaj6y65d43xmzd1zqe560
  text: 'TRIAGE 2026-12-10: DONE — 533052fb on origin/main (^zjbkcwk, step 3, as the comment of 2026-12-07 planned) adds the `SessionSearchError.invalidCursor` throws: `Search/TranscriptSearchCursor.swift:35,87` and `Search/TranscriptSearchIndex+Search.swift:60`; tests `aCursorOfAnotherQueryIsInvalid` and `aCursorOfAnotherPreferredFolderIsInvalid` in `TranscriptSearchPageTests.swift:271,283`.'
  timestamp: 2026-12-10T11:27:25.918085+00:00
position_column: done
position_ordinal: ffffffffb380
title: A wrong cursor of a transcript search gives INVALID_CURSOR
---
## Why
Today a wrong cursor of a session search gives SEARCH_FAILED, because the port of our searcher has no typed error for it. A client cannot see that it must start the search again.

## Waits for
The commit id of Multitool with this type, from the coordinator. It is not on its `main` yet, and it is not a part of the common pin move (^85vyvwt).
```swift
public enum SessionSearchError: Error, Sendable, Equatable { case invalidCursor(String) }
```

## Work
- [ ] `AgentTranscriptSearcher` throws `SessionSearchError.invalidCursor(cursor)` from `search(_:)`, with the cursor of the request, for a cursor that it cannot read or that is too old. The signature of `search` does not change.
- [ ] Each other error stays as it is, and Multitool gives SEARCH_FAILED for it.
- [ ] Tests through the endpoint and through the tool: a text that is no cursor, a cursor that is too old, and an index that fails.
- [ ] The full `swift test` is green.
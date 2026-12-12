---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fvaybhw943xasn5ten04k8
  text: 'TRIAGE 2026-12-10: DONE — a9282f06 on origin/main (^0xrs2jj): the external session index pages with `ListPaging.page` of Extras, ordered by `displayDate` then path (a keyset, not a place number); a cursor of another query gives `ExternalSessionError.invalidCursor` (`Import/ExternalSessionIndex.swift:1132-1160`); tests in `ExternalSessionIndexPageTests.swift`.'
  timestamp: 2026-12-10T11:27:38.353646+00:00
position_column: done
position_ordinal: ffffffffb580
title: The cursor of the external sessions stays correct when the list changes
---
## Why
Found by a reviewer of Multitool by reading, not by a run (coordinator, 2026-12-06). The cursor of our index of the external sessions is a place number (`ExternalSessionPaging`, `Import/ExternalSessionIndexSupport.swift`). When a session arrives or goes away between two calls, a client can lose a session or get it two times. A new session of another agent is the normal case. The endpoint has this today, and the tool has it with Multitool 2f7a4801, which gives `list sessions` and `list external sessions` a `cursor`.

## When
In step 3, with 01M971SE938YX85J4MZ2T1NTJZ (the search with two lists and one cursor).

## Work
- [ ] A test first: add and remove a session between two pages. No session is lost, and no session comes two times.
- [ ] A stable cursor: the order value and the id of the last item. The item of the cursor can be removed, and the next page is still correct. Two items with the same order value are sorted by the id.
- [ ] A session whose order value changes between two pages (a new message) can move. Write on this card what the client sees, and test it.
- [ ] Check each other cursor of ours for the same form: the sessions, the search, the catalogs, the models, the settings.
- [ ] A cursor of the old form gives the invalid cursor error, not a wrong page.
- [ ] Multitool 2f7a4801 needs Extras de9e760 or later. An endpoint list with no `first` or `limit` gives each item: check our lists and their tests.
- [ ] The full `swift test` is green. #bug
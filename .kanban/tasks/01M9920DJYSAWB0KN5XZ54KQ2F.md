---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fvac0mr13crtzqrv6bxyyn
  text: 'TRIAGE 2026-12-10: DONE — a9282f06 (^0xrs2jj) on origin/main: the external session index uses the shared page (`ListPaging` keyset): the cursor holds `pageDate` (displayDate in ms) and `pageID` (the path), Import/ExternalSessionIndexSupport.swift:17-40, and a bad cursor throws `ExternalSessionError.invalidCursor` (ExternalSessionIndex.swift:1142).'
  timestamp: 2026-12-10T11:27:19.572674+00:00
position_column: done
position_ordinal: ffffffffb980
title: The cursor of the external sessions holds the date and the path of the last row
---
## Why
From a review in Multitool (its card 01M96RTSA310CA972S1P0JA6SB, `SessionsToolExternalOperations.swift:213`). The cursor of `list external sessions` and of the `externalSessions` field is the cursor of the HOST, which `ExternalSessionPaging` (`Import/ExternalSessionIndexSupport.swift`) makes from the PLACE of the next row. The order is `displayDate`, so a file that is removed, or a session that gets a new record, between two pages loses a row or gives one row two times.

## What
- The host cursor holds the date and the path of the last row (a keyset), as each page of the catalog does (`ListPaging.page` of Extras: its cursor holds the order value and the id).
- An old cursor that does not read gives `INVALID_CURSOR` (as the catalog pages do).

## Test
A page, then a removal of a row before the cursor and a new record for a row after it, then the next page: no row lost, none given two times. No time in the test.

## When
Not now; before the pages of our endpoints are called done (^gpn3sk6). #bug
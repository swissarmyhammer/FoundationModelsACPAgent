---
comments:
- actor: wballard
  id: 01m9p61qr3a0zq6pr8pfsz21mk
  text: 'lane teardown: started'
  timestamp: 2026-12-12T22:30:17.603612+00:00
- actor: wballard
  id: 01m9p6rpxn0byrx6a74fted3q2
  text: 'lane teardown, landed b994e6bb: ConnectionTable.forget(_:) removes owner, starter and hold at the end of the teardown of a root session (and at delete). Test ConnectionTableTests.closedSessionsLeaveNoOwnerAndNoStarterAndAResumeSetsTheOwnerAgain: 3 sessions open/close, counts return to start; resume of a closed id sets the owner again. Green.'
  timestamp: 2026-12-12T22:42:50.421791+00:00
position_column: done
position_ordinal: ffffffffffb980
title: The connection table keeps the owner and the starter of each session that closed
---
Found by lane lifecycle (card ^1xa46ze). The agent now removes the entry of a closed root session from its session table at the end of the teardown. The ConnectionTable (Agent/ConnectionTable.swift) keeps one owner row and one starter row for each session id (`owners`, `starters`), and nothing removes them when the session closes while its connection stays open. An app with one long connection grows these two dictionaries by one entry each for each session that it opens and closes. A resume of a closed id sets the rows again (`take`). ## Acceptance Criteria - [ ] The rows of a closed root session leave the table at the end of its teardown, or are read from the store. - [ ] A resume of the closed id still gives it the connection of the request as owner. ## Tests - [ ] Open and close N root sessions on one connection: the count of the rows goes back to its start. #bug
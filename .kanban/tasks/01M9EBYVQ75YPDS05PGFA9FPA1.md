---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9ecgg22rjvanp9zmmvrmnv8
  text: 'Facts (lane m5pr2v5): (1) SessionForkHandlerTests.swift:1470:5 `Expectation failed: try await Self.forks(in: source.fixture).isEmpty`: after a cancel of the source, the directory still had a fork. (2) MCPCompositionTests.swift:987:5 `built.mcpServerOutcomes == [...]`: the third server (a client server) was `.failed(reason: .tooManyOpenFiles)`, not `.connected`: the process ran out of descriptors under the full run''s load (FolderWatch 3256d473); that one is the descriptor census, not an order race.'
  timestamp: 2026-12-09T21:49:17.250077+00:00
- actor: claude-code
  id: 01m9fv85pq4fyjg7gsqc2gchke
  text: 'TRIAGE 2026-12-10: READY — no fix commit names ^fa9fpa1 on any branch. 09434cfc on main only marks known issues of other cards. (1) SessionForkHandlerTests: find the race of the cancel wait and make it deterministic. (2) The MCPCompositionTests failure was tooManyOpenFiles, so it goes with the descriptor census (^dbhyex5, ^2x6wdc2); check whether the outcomes order is still an assumption.'
  timestamp: 2026-12-10T11:26:07.575402+00:00
- actor: wballard
  id: 01m9n4a94fykv0nhanbbnrjs4f
  text: 'Lane tests (landed 24d7a9b6). (2) MCPCompositionTests.theOutcomesListConfigServersFirstThenClientServers: the order is by design (connectServers connects one server after the other; refusals come last), so the order was not the race. The test context used the REAL connect time limit (CatalogContext.mcpConnectTimeLimit): under load a stdio server can miss it and give .failed instead of .connected. makeContext now sets the limit to nil. No red step possible for a load fault; the cause is read from the code. (1) The tool fork cancel wait: new test aCancelledToolForkThatFindsTheRecordAtOnceRegistersNoFork forces the bad order (the build is held until the cancel took effect and the projector recorded the call, so the build finds the record at once with a cancelled task). It PASSED on the unchanged product, so that order is already handled; I found no other order in the code. The test stays as a regression guard. Card stays open: the cause of the 403 s failure is still unknown.'
  timestamp: 2026-12-12T12:40:45.967962+00:00
- actor: wballard
  id: 01m9p7jfk4504hbr9z97wd10bx
  text: 'Landed 8ac9b5ec. (1) the two cancel tests of a tool fork read the forks after the end of the build only; the build ends before the session directory removes the recording node of the refused fork, and a cancel does not make the answer wait for its tool bodies. They now wait for the removal of the fork folder (kernel event, no clock); a build that returned a fork skips the wait and the test fails on the fork. (2) outcomes order is by roster index and the connect has no time limit since c877e096; new test theOutcomesKeepTheRosterOrderWhenTheConfigServerConnectsLast holds the config connect until the other two are recorded. Filtered: SessionForkHandlerTests cancel tests + MCPCompositionTests theOutcomes* green.'
  timestamp: 2026-12-12T22:56:54.884918+00:00
position_column: done
position_ordinal: ffffffffffbe80
title: 'Two tests fail now and then in whole runs: a tool fork''s cancel wait, and the MCP outcomes order'
---
Seen in lane m5pr2v5's bisect run of 8c0f1ce7 (m5u1, 2026-12-09); both passed in the lane's two other gate runs. (1) `SessionForkHandlerTests.aCancelEndsTheWaitOfAToolForkForItsCallRecord` (an earlier fix of this test: card a902gj3; find what it still waits on, under load); (2) `MCPCompositionTests.theOutcomesListConfigServersFirstThenClientServers` (an order assumption: config servers first, then client servers: the order may depend on which server answers first). By the user's rule: no repeat runs; read each test, find the race, make it deterministic (an event, a gate, or a set/ordered-by-design check), and show it with a red step that forces the bad order. #tests
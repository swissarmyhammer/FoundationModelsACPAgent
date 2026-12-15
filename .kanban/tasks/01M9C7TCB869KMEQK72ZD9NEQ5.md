---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fvah2j1z1hbpqnpydg4anc
  text: 'TRIAGE 2026-12-10: READY — no commit names ^zd9neq5 on main or watcher/one; the hc9q8th pins (Skills 9aeb145, FolderWatch bffb8f4) are on main. Next: read the time of this test in one full run; if still long, stamp steps 1-6 in that run and fix the long wait.'
  timestamp: 2026-12-10T11:27:24.754856+00:00
- actor: wballard
  id: 01m9n4a6wbcbgf3nq2dt4zy3nk
  text: 'Lane tests analysis (no full run was made: the rules forbid it). The long time is very likely the WAIT FOR A SLOT, not a step of the test: every test with a harness takes a slot of HarnessTestGate (SlotQueue, FIFO, width 64) when it makes its first harness, which is step (1) of this test, and Swift Testing counts that wait in the time of the test. In a full run of about 4800 tests that start together, the late tests of the FIFO queue wait for hundreds of seconds, and the same test alone takes 0.47 s. So the number 709 s is queue time. To prove it in the next full run, the lead can read the order of the starts in the log. No code change made; the card stays open until a full run shows the time of the test with the slot wait left out.'
  timestamp: 2026-12-12T12:40:43.659723+00:00
- actor: wballard
  id: 01m9nskjj8eva973qb17m7yfwm
  text: 'Obsolete: the 709 s was the wait for a slot of the test gate behind two hung tests (denied-question tests, fixed in 4ec10efb); the full run now takes 397 s.'
  timestamp: 2026-12-12T18:52:50.632909+00:00
position_column: done
position_ordinal: ffffffffffad80
title: GraphQLTunnelTests.anUnsubscribeEndsOnlyTheSubscriptionOfItsOwnConnection takes 709 s in a full run and 0.47 s alone
---
Found in lane K's gate run (m5u1, 6cce4d9b). Alone: 0.47 s. All its waits gate on events; no time limit. Waits in order: (1) TunnelFixture.make: AgentClientHarness.makeAgent(), two connections with initialize, openSession each (session/new, full composition); (2) two subscribe calls on folderProbe; (3) two GraphQLTunnelRecorder.wait for the first event of each stream; (4) unsubscribe, then log.endedStreams.wait(== 1); (5) external.close(): connection close then session teardown; (6) log.endedStreams.wait(== 2). Candidates under load: the two session/new compositions; the session teardown in external.close() (skillsRegistry.stopWatching() waited up to 49.8 s in teardowns, seven stops released together: the FolderWatch actor turn, now fixed by Skills 9aeb145 + FolderWatch bffb8f4). TO DO: at the hc9q8th pins, check the time of this test in the next full run; if still long, stamp steps 1–6 in ONE full run and fix the wait that is long. #tests
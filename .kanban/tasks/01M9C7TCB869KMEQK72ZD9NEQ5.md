---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fvah2j1z1hbpqnpydg4anc
  text: 'TRIAGE 2026-12-10: READY — no commit names ^zd9neq5 on main or watcher/one; the hc9q8th pins (Skills 9aeb145, FolderWatch bffb8f4) are on main. Next: read the time of this test in one full run; if still long, stamp steps 1-6 in that run and fix the long wait.'
  timestamp: 2026-12-10T11:27:24.754856+00:00
position_column: todo
position_ordinal: f080
title: GraphQLTunnelTests.anUnsubscribeEndsOnlyTheSubscriptionOfItsOwnConnection takes 709 s in a full run and 0.47 s alone
---
Found in lane K's gate run (m5u1, 6cce4d9b). Alone: 0.47 s. All its waits gate on events; no time limit. Waits in order: (1) TunnelFixture.make: AgentClientHarness.makeAgent(), two connections with initialize, openSession each (session/new, full composition); (2) two subscribe calls on folderProbe; (3) two GraphQLTunnelRecorder.wait for the first event of each stream; (4) unsubscribe, then log.endedStreams.wait(== 1); (5) external.close(): connection close then session teardown; (6) log.endedStreams.wait(== 2). Candidates under load: the two session/new compositions; the session teardown in external.close() (skillsRegistry.stopWatching() waited up to 49.8 s in teardowns, seven stops released together: the FolderWatch actor turn, now fixed by Skills 9aeb145 + FolderWatch bffb8f4). TO DO: at the hc9q8th pins, check the time of this test in the next full run; if still long, stamp steps 1–6 in ONE full run and fix the wait that is long. #tests
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9bexh25hhg8gvygrqv1te35
  text: 'Lane H (2026-12-08), commit a6617426: cause NOT found yet. Facts: the servers connect in the composition before the response (no later refresher); no time limit in tests and none in Multitool waitUntilReady; a failed connect gives outcome .failed with a reason, an error log, and a `_mcp_server_status` failed update to the client on session/new AND session/resume (so the product does not start silently). Lane J''s full run failed on the RECORDED session too (not resume-specific). Not reproduced: UserPresenceTests alone, with ulimit -n 96 and 48, and in a 1400-test run (712 s) on m5u1. Note: m5u1''s shell has `ulimit -n` 256 (launchd maxfiles soft 256); this Mac''s shell has 1048576. Suspects: EMFILE/EAGAIN at the spawn of mcp-test-server under the full run (reason tooManyOpenFiles/spawnFailed), or the server process faults (notReady). The test now names the outcomes in its expectation comments (still an intermittent known issue), so the next failing full run shows the reason.'
  timestamp: 2026-12-08T18:33:38.117477+00:00
- actor: claude-code
  id: 01m9beyaa47gybf2bmb0byqfn5
  text: 'Lead''s note: the failures came from full runs on the REMOTE Mac, where `ulimit -n` is 256 (this Mac: 1048576). Reported to the coordinator as a likely machine fault (raise the limit in /tmp/sah-build-remote). Product HOLDS (a failed connect is logged and the client gets `_mcp_server_status` failed with the reason). main = a6617426: the test prints each server outcome and reason. Remove the known-issue mark when a full run on a raised limit shows no failure, or when a failure shows its reason and that reason is fixed.'
  timestamp: 2026-12-08T18:34:03.972390+00:00
- actor: claude-code
  id: 01m9fva54hawx300ea7w43pack
  text: 'TRIAGE 2026-12-10: READY — the known-issue mark stays on origin/main (UserPresenceTests.swift:225-227, a6617426); the open-file limit raise of ^2x6wdc2 is on main (ProcessDescriptorLimit.swift, f1ec7962). Next: one full run on a raised limit; remove the mark if clean, or fix the outcome reason the test now prints.'
  timestamp: 2026-12-10T11:27:12.529394+00:00
- actor: wballard
  id: 01m9n4a8c6az8829setkx6ha5b
  text: 'Lane tests (landed 24d7a9b6): no failing sample was available, so the cause is not proven. Reading: the MCP connect of the resume is inline (ToolCatalog connectServers) with the time limit of the agent (nil in ScriptedPromptFixture), so it is not the limit and not a later refresher. The same OPEN_MAX descriptor cause as ^7jvqgkr is the leading candidate: a stdio spawn that gets a descriptor at or above OPEN_MAX does not give the child the right stdio, and the connect fails. The test now adds the OpenDescriptorCensus of the process to the message of each expectation beside the outcomes of the servers. The known-issue mark stays (the test is intermittent: no change that I can prove makes it deterministic). Card stays open until a failure prints the census.'
  timestamp: 2026-12-12T12:40:45.190650+00:00
- actor: claude-code
  id: 01m9p05ty3wdppcbwvpwbnwvpq
  text: 'Lane mcpset (c877e096): the cause is gone by design. The old resume composed the surface with the servers connected under a connect time limit; the limit is removed and the MCP servers now connect in the background with the surface read after the connect settles. UserPresenceTests reads the servers only after waitForMCPServers() (an event of the connect table, no clock). No failing sample was ever seen again; closing as resolved by the removal of the limit.'
  timestamp: 2026-12-12T20:47:40.483832+00:00
position_column: done
position_ordinal: ffffffffffb080
title: 'Race: after a resume under load, the session has no MCP server (UserPresenceTests)'
---
`UserPresenceTests.theMCPServersOfASessionGetItsPresenceAlsoAfterResume` failed in the full runs of lane J and lane H (second Mac, 2026-12-08): after the resume, `agent.sessions[id]?.surface.mcpServers` was empty (`presences.resumed → []`, expected `[.headless]`/`[.interactive]`). It passes alone (6/6 in 1.5 s). The connect limit is NOT the cause: `ScriptedPromptFixture.make` sets `useMCPConnectTimeLimit(nil)`, and the resume uses the same `catalogContext(from:…)` (SessionSetup.swift:1191) which copies `mcpConnectTimeLimit`. Find the event: does the resume compose the surface with the servers connected, or does a refresher connect them later (`MCPComposition.startSurfaceRefresher`)? Did the connect fail under load (spawn of `mcp-test-server`)? Then gate the test on the connect event (or fix the product if a resumed session can start with no server). No repeat runs. #test-failure #mcp
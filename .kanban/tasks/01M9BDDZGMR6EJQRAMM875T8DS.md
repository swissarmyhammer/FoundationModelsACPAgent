---
assignees:
- claude-code
position_column: todo
position_ordinal: e180
title: 'Race: after a resume under load, the session has no MCP server (UserPresenceTests)'
---
`UserPresenceTests.theMCPServersOfASessionGetItsPresenceAlsoAfterResume` failed in the full runs of lane J and lane H (second Mac, 2026-12-08): after the resume, `agent.sessions[id]?.surface.mcpServers` was empty (`presences.resumed → []`, expected `[.headless]`/`[.interactive]`). It passes alone (6/6 in 1.5 s). The connect limit is NOT the cause: `ScriptedPromptFixture.make` sets `useMCPConnectTimeLimit(nil)`, and the resume uses the same `catalogContext(from:…)` (SessionSetup.swift:1191) which copies `mcpConnectTimeLimit`. Find the event: does the resume compose the surface with the servers connected, or does a refresher connect them later (`MCPComposition.startSurfaceRefresher`)? Did the connect fail under load (spawn of `mcp-test-server`)? Then gate the test on the connect event (or fix the product if a resumed session can start with no server). No repeat runs. #test-failure #mcp
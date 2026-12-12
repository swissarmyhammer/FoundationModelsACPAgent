---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9bk23yybv7cvhqqvt39f50m
  text: 'Router main 32a832ea (^a3vfntc there): `replaceTools(_:)` on the session and on the directory; new event `SessionEvent.toolsChanged(names: [String])`; `LanguageModelSessionBackend.appliesReplacedTools` (default false; a backend that must take new tools returns true and implements `replacingTranscript(_:tools:)`; our stubs need nothing). This is the API for this card (enable/disable of an MCP server reaches the running sessions). AT THE NEXT ROUTER PIN: add the arm `case .toolsChanged: break` (or forward it, if ACP has a tool-list update) in the switch of `ACPEventTranslator.swift` (~:357; it has `@unknown default` at ~:573, so today it is a WARNING, not a break).'
  timestamp: 2026-12-08T19:46:02.846630+00:00
- actor: claude-code
  id: 01m9fv9vz6xjms7h4bpv31e88z
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — d8ba1749 (^fty10wn) gives Multitool''s `MCPSessionConnections` to the `MCPServerRegistry` as `connections:` and attaches/detaches each session''s servers, so a disable/trash ends the connection in running sessions and the item gets its connections (Multitool `MCPServerConnections`: connections per session, reconnect, disconnect); 3a7669dd (^zwscner) reconnects an edited server with the transport maker. Not on origin/main b1f2493c.'
  timestamp: 2026-12-10T11:27:03.142083+00:00
- actor: wballard
  id: 01m9n249282zxdn0fwcmjjdxqb
  text: 'MCPSessionConnections is given to the registry (d8ba1749): a disable or enable reaches each running session and an edit reconnects it (3a7669dd). Tests: MCPSessionDisconnectTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.'
  timestamp: 2026-12-12T12:02:32.136968+00:00
position_column: done
position_ordinal: ffffffffd680
title: Enable and disable of an MCP server reach the sessions that run
---
## Why
Order of the user (2026-12-07): "mcp tools connection needs to be on our standard noun operations", and "enable and disable need to be part of our standard operations". `enable <noun>` and `disable <noun>` stay as standard operations of each noun with an `enabled` state (contract, TestudoApp 7ae20851); the edit also takes `enabled`.

Today `enabled` of an MCP server is read only when a session starts. So `enable mcp server` and `disable mcp server` do nothing to a live session, and `MCPServer.reconnect()` has no caller. This part is ours and is not optional.

## Design
From the Multitool card 01M98AB8EBB3R9A58NEGV0WEKM. Read it first; the coordinator sends the Multitool id.

## Work
- [ ] A change of `enabled` reaches each session that runs: disable ends the connection and removes the tools of that server from the session (the surface refresher); enable connects it and adds them. A session that is in a turn: write here what happens to a call that runs.
- [ ] The item of the server shows `connections: [{sessionId, state, reason}]`, one for each live session.
- [ ] A reconnect of a failed server uses `MCPServer.reconnect()`, if the design says so.
- [ ] Tests with a test MCP server and two sessions: disable, enable, the connections field, and a server of a client (`session/new` `mcpServers`) that the user list does not own.
- [ ] The full `swift test` is green.
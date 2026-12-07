---
assignees:
- claude-code
position_column: todo
position_ordinal: b580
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
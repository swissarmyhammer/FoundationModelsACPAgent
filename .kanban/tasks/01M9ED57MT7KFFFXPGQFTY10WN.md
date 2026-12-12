---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv8a40v0y5g78ck357pn6n
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — d8ba1749 "a disabled MCP server disconnects in the running sessions (^fty10wn)". RoutedACPAgent.swift:304/791 holds the one MCPSessionConnections. It is on origin/watcher/one only.'
  timestamp: 2026-12-10T11:26:12.096864+00:00
- actor: wballard
  id: 01m9n26p0keb2kes2fp75kwkza
  text: 'A disabled MCP server disconnects in running sessions: sessions attach to MCPSessionConnections. Commit d8ba1749; tests MCPSessionDisconnectTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.'
  timestamp: 2026-12-12T12:03:50.931604+00:00
position_column: done
position_ordinal: ffffffffec80
title: 'A disabled MCP server disconnects in running sessions: attach our sessions to Multitool''s MCPSessionConnections'
---
From Multitool (2026-12-09; the coordinator's decision: a SECURITY defect): Multitool main 294b9591 makes a DISABLE of an MCP server disconnect it in running sessions, but only when the host attaches its sessions. Today a person's disable leaves the server connected in each running session (new sessions are right: `composeEnabledRoster` mounts only enabled servers).
WORK: (1) create ONE `MCPSessionConnections` and pass it as `connections:` to `MCPServerRegistry`; (2) `attach` at each session start with that session's MCP servers; (3) `await detach` at session end, BEFORE `MCPServerPool.shutdownAll()`. Then a disable reaps the stdio process or closes the http connection, the tools leave at the next submission boundary, later calls get `MCP_SERVER_DISABLED`, a call in flight ends `.lost` with the reason, and an enable reconnects. Tests (test first): a running session's MCP server is disabled → its tools leave at the next submission and a later call gets MCP_SERVER_DISABLED; an enable reconnects; a session close detaches before the pool shutdown. In the joined watcher+strict branch (Multitool ≥ 294b9591). #security
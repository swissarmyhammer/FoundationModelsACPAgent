---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9bf02hts4nj2mqsfchw1ghh
  text: 'APPROVED by the coordinator (2026-12-08): one bootstrap that RAISES the soft open-file limit to min(hard, OPEN_MAX) at start, in the CLI, plus a public call for a host app, with a log of both values (usual practice; nothing a person sees changes). ORDER: (1) measure first: the count for each part with `lsof`, written on this card; (2) then build; (3) tell testudoapp-a4 the public call and the commit id (the app calls it at its start, its own card). Start AFTER the first green of lane L (mjb8t4v), not before.'
  timestamp: 2026-12-08T18:35:01.562123+00:00
position_column: todo
position_ordinal: e280
title: 'Open-file limit of the product: does the agent raise RLIMIT_NOFILE at start? Count the descriptors per session'
---
Coordinator's question (2026-12-08), from the remote Mac fault (`ulimit -n` 256 made MCP connects fail in full runs). 256 is also the soft limit that macOS gives a process that a person starts from Finder or a plain Terminal (our session shells have 1048576).

FACT (read 2026-12-08): `Sources/acp-agent/DescriptorLimitBootstrap.swift` only LOWERS a soft limit above `OPEN_MAX` (10240; spawn refuses a descriptor ≥ OPEN_MAX), and only the `acp-agent` CLI calls `bound()`. Nothing RAISES the soft limit: an agent started from Finder (or the app that hosts the library) runs at 256.

WORK: (1) MEASURE the descriptors of one session and of each part: the base of the agent (stores, sqlite indexes, logs, FSEvents), each session (transcript files, history, snapshot store, the session's folder watch), each stdio MCP server (pipes), each shell command, each code-context index, each marketplace. Method: `lsof -p` of the agent process before and after each step in a test or a CLI run; write the count per part on this card. (2) Then the count of sessions/MCP servers that fit in 256. (3) Proposal: at start, raise the soft limit to min(hard, OPEN_MAX) (one bootstrap for the CLI AND a public call for a host app such as Testudo), and log both values; keep the OPEN_MAX bound. Ask the coordinator before the change (the app's process is the app's). #performance #mcp
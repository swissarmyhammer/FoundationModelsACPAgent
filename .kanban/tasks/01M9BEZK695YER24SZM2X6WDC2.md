---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9bf02hts4nj2mqsfchw1ghh
  text: 'APPROVED by the coordinator (2026-12-08): one bootstrap that RAISES the soft open-file limit to min(hard, OPEN_MAX) at start, in the CLI, plus a public call for a host app, with a log of both values (usual practice; nothing a person sees changes). ORDER: (1) measure first: the count for each part with `lsof`, written on this card; (2) then build; (3) tell testudoapp-a4 the public call and the commit id (the app calls it at its start, its own card). Start AFTER the first green of lane L (mjb8t4v), not before.'
  timestamp: 2026-12-08T18:35:01.562123+00:00
- actor: claude-code
  id: 01m9bngvjz7z1xwtmvxxscdpmy
  text: 'HELP CARD (self-contained; approved by the coordinator). FILES: Sources/acp-agent/DescriptorLimitBootstrap.swift, a new public call in Sources/FoundationModelsACPAgent (for a host app, for example `ProcessDescriptorLimit.raiseForAgent()`), README/ARCHITECTURE line, and the tests of `bound(calls:)`. ACCEPTANCE: (1) the measured descriptor counts per part (base, one session, one stdio MCP server, one shell command, one code index, one watch) with `lsof`, written on this card; (2) at start the soft RLIMIT_NOFILE is raised to min(hard, OPEN_MAX) and lowered above OPEN_MAX as today, with a log of both values; the CLI calls it, and the public call exists for an app; (3) tests over the stand-in calls: raise from 256, keep at OPEN_MAX, lower above OPEN_MAX, a failed setrlimit is logged and not fatal; filtered run green on the remote Mac. Then tell testudoapp-a4 the call (through the lead). Base: origin/main; branch `help/2x6wdc2`.'
  timestamp: 2026-12-08T20:29:02.943930+00:00
- actor: claude-code
  id: 01m9bxba5jg26ffkmeaay04kp6
  text: 'DONE by Router (help branch `help/2x6wdc2` 4dac43bb; reviewed; merges with lane K, whose full run covers it). `ProcessDescriptorLimit.adjustForAgent()` (public): soft = min(hard, OPEN_MAX) (source `setrlimit(2)` COMPATIBILITY); raises from 256, lowers above OPEN_MAX; reads again after the write; logs before and the real after; a failure is a warning. The CLI calls it; the old `DescriptorLimitBootstrap` goes. Tests 20/20. MEASURED COUNTS (`proc_pidinfo PROC_PIDLISTFDS`, Benchmarks `DescriptorCountBenchmarks`): base +20 (19 vnode, 1 kqueue); first session +9; each more session +10, a close gives back 7 (3 STAY); an empty surface +6; a stdio MCP server +2 pipes (all back at shutdown); a running shell command +11, 6 STAY after it ends (4 pipe, 2 kqueue) while the surface is open; a code index +14 (all back); a watch: first folder +9, each more +8 (all back). At 256: about 23 plain sessions, or 7 with a code index and a watch, or 111 MCP servers. Tell testudoapp-a4 the call after the merge to main.'
  timestamp: 2026-12-08T22:45:49.874991+00:00
- actor: claude-code
  id: 01m9fva6rz33tcewqr3vpmm5hf
  text: 'TRIAGE 2026-12-10: DONE — on origin/main 2d92d35b, 4dac43bb, merge f1ec7962 (^2x6wdc2): Sources/FoundationModelsACPAgent/ProcessDescriptorLimit.swift (`adjustForAgent()`, public), called by Sources/acp-agent/AcpAgentCommand.swift; the measured counts are on this card. The leak it found is ^dbhyex5.'
  timestamp: 2026-12-10T11:27:14.207659+00:00
position_column: done
position_ordinal: ffffffffbc80
title: 'Open-file limit of the product: does the agent raise RLIMIT_NOFILE at start? Count the descriptors per session'
---
Coordinator's question (2026-12-08), from the remote Mac fault (`ulimit -n` 256 made MCP connects fail in full runs). 256 is also the soft limit that macOS gives a process that a person starts from Finder or a plain Terminal (our session shells have 1048576).

FACT (read 2026-12-08): `Sources/acp-agent/DescriptorLimitBootstrap.swift` only LOWERS a soft limit above `OPEN_MAX` (10240; spawn refuses a descriptor ≥ OPEN_MAX), and only the `acp-agent` CLI calls `bound()`. Nothing RAISES the soft limit: an agent started from Finder (or the app that hosts the library) runs at 256.

WORK: (1) MEASURE the descriptors of one session and of each part: the base of the agent (stores, sqlite indexes, logs, FSEvents), each session (transcript files, history, snapshot store, the session's folder watch), each stdio MCP server (pipes), each shell command, each code-context index, each marketplace. Method: `lsof -p` of the agent process before and after each step in a test or a CLI run; write the count per part on this card. (2) Then the count of sessions/MCP servers that fit in 256. (3) Proposal: at start, raise the soft limit to min(hard, OPEN_MAX) (one bootstrap for the CLI AND a public call for a host app such as Testudo), and log both values; keep the OPEN_MAX bound. Ask the coordinator before the change (the app's process is the app's). #performance #mcp
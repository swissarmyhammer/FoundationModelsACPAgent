---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m96veyeaqcke7ds3bfnf1ngg
  text: |-
    Decision of the coordinator (swissarmyhammer-92, 2026-12-06). The user can reverse it.
    - `session/new` and `session/resume` return at once, with the servers in the background: `connecting`, then `connected` or `failed`.
    - The first prompt waits for the servers that still connect, until the person cancels it.
    - The wait is visible: the state of each server that the prompt waits for goes to the client. The app can show it, and the person can cancel, or continue without that server. This answers the open question on this card with yes. If "continue without that server" needs a new name on the wire, ask the coordinator.
    - A headless `run` has the same wait and ends on its cancel. Say what `run` prints while it waits. Proposal: one line on stderr with the names of the servers that it waits for, and one line when each one is connected or failed. stdout has only the answer.
    - The limit then has no use and goes away.
    - The coordinator tells TestudoApp, and asks Multitool for a typed timeout and for a connect that reads a cancel.
    Start this after the first part of ^4f67w8y (the typed reason `connectTimedOut`) is pushed.
  timestamp: 2026-12-06T23:36:39.626573+00:00
- actor: claude-code
  id: 01m96wscd5fdbnz8b0e4sdgw74
  text: 'The first part of ^4f67w8y is pushed (ac8139cf), so this card can start. State there: the typed reasons `connectTimedOut` and `connectCancelled`, and the gate tests in `MCPConnectEndTests`. The servers still connect one after the other, so each server that does not answer adds its own limit to the start of a session. This card must solve that too.'
  timestamp: 2026-12-06T23:59:50.181167+00:00
- actor: claude-code
  id: 01m9fva84zc6wps3f1qxy42xrf
  text: 'TRIAGE 2026-12-10: READY — the coordinator decided the design (comment of 2026-12-06) and ^4f67w8y is pushed (ac8139cf). Not done: `MCPComposition.connectServers` (`Tools/MCPComposition.swift:667-697` on origin/main) still connects each entry one after the other, and `ToolCatalog.swift:1051` awaits it. Start after watcher/one merges: it changes the same area (`MCPSessionConnections`, ^fty10wn, ^zwscner).'
  timestamp: 2026-12-10T11:27:15.615273+00:00
- actor: wballard
  id: 01m9n3tt7mrvnqx9n9kk9b668t
  text: 'Lane settings (2026-12-12): picked up in worktree FoundationModelsACPAgent-settings (branch lane/settings, from main 7fc77ca7).'
  timestamp: 2026-12-12T12:32:19.188631+00:00
- actor: wballard
  id: 01m9n624766cb8rcbsw4whpa5c
  text: 'NOT DONE by lane settings (2026-12-12), left open. Read of the code (main 0b084eeb) for the next lane: today ToolCatalog.composeRest awaits MCPComposition.connectServers (sequential loop over roster entries), registers the connected servers in the pool, calls builder.withMCP(servers:) and builds the registry; the outcomes (BuiltRegistry.mcpServerOutcomes, SessionSurface.mcpServerOutcomes) are read at session setup by reportMCPServerStatus (SessionSetup.swift) and by many tests (MCPCompositionTests, ToolModeTests, MCPServerStatusReportTests, MCPConnectEndTests). Design needed: (1) connectServers connects entries at the same time (task group), outcomes in roster order; (2) composeRest builds the registry with no MCP server and starts a background connect task that, for each server, adds it to the pool and calls SurfaceRefresher.addServer (exists in Multitool, SurfaceRefresher.swift) and updates a live outcome table (a class with an async outcomes accessor and a change stream) that reportMCPServerStatus posts as connecting then connected/failed; (3) the prompt start awaits that table until the person cancels the prompt (the wait is visible through the status updates; the ''continue without that server'' action needs a wire name: ask the coordinator); (4) acp-agent run prints one stderr line per waited server and one when it connects or fails; (5) delete MCPComposition.connectTimeLimit, CatalogContext.mcpConnectTimeLimit and the timeLimit parameters, then the connectTimedOut reason; (6) tests with gates (never answers, answers late, prompt cancel, session close); the faulted-state test of ^9pg6dpr goes with this. This touches the session start path and about 30 existing tests, so it needs its own lane.'
  timestamp: 2026-12-12T13:11:15.942143+00:00
- actor: wballard
  id: 01m9p2bdydc1myd4tnb0d4kv1n
  text: 'Open corner found by the pins6 full run (not fixed): a person disables a server while its first connect still runs, then enables it. The disable ends the connect (outcome connectReplaced) and shuts its StdioServerProcess down; the server leaves the attachable set; an enable then reaches a shut-down process (''was shut down, and it does not start again'') or no connection. MCPSessionDisconnectTests.anEnableConnectsTheServerAgain was racy because of it; fixed in the test only (357aa302: the fixture waits for the servers). Product follow-up: keep the replaced server attachable AND give the enable a fresh StdioServerProcess.'
  timestamp: 2026-12-12T21:25:40.941822+00:00
- actor: claude-code
  id: 01m9qgdk7j3103gh6rkwrzjmz4
  text: 'Landed on main c877e096 (card completed). MCPBackgroundConnect connects each roster server at the same time with no time limit; connectTimeLimit and FailureReason.connectTimedOut are gone. The registry is built with no MCP server; each connected server goes to the pool and to SurfaceRefresher.addServer before its outcome is connected. Live table: _mcp_server_status sends connecting, then each change; the first prompt waits (PromptStateOwner.wait) until session/cancel. Going on without a server = turn it off through the mcpServers endpoint (connect ends as connectReplaced); no new wire name. acp-agent run writes ''mcp <name> <status> [reason]'' on stderr (not with --quiet). Also landed: StdioSpawnLine (Multitool child pipe ends are not close-on-exec, so concurrent spawns share them; Multitool should fix it) and SettingsStore.defersWatches (agent start keeps one stream start). Filtered runs: 455 + 152 tests green; the broad Models/Settings/Marketplace pass had one failure (SessionStartWatchTests), fixed by defersWatches. Known open corner (see the 21:25 comment): disable during the first connect, then enable.'
  timestamp: 2026-12-13T10:50:46.386740+00:00
position_column: done
position_ordinal: ffffffffffb180
title: The MCP servers connect in the background, and a session starts at once
---
## Why
Found during ^4f67w8y (2026-12-06). `session/new` and `session/resume` wait for `MCPComposition.connectServers`, which connects the servers one after the other. One slow server holds the session and each server after it. Thus a time limit is necessary today, and a good but slow server is recorded as failed on a busy computer. The first part of ^4f67w8y keeps the limit that Multitool owns and gives the typed reason `connectTimedOut`. This card removes the need for the limit.

## Waits for
The answer of the coordinator for the design below, because a client sees the change.

## Design (proposal)
- `session/new` and `session/resume` return at once. The servers connect at the same time in the background.
- The client sees the status `connecting`, and then `connected` or `failed`. The wire has these values already.
- The first prompt waits for the servers that still connect, until the user cancels the prompt. A server that never answers does not hold the start of the session, and the user sees what the prompt waits for.
- `SurfaceRefresher.addServer(_:)` adds a server that connects later. Its tools are there from the next submission.
- A headless `run` uses the same rule: its one prompt waits for the servers.

## Work
- [ ] Open question: can the user stop the wait for one server and continue the prompt without it?
- [ ] Tests with gates: a server that never answers, one that answers late, a cancel of the prompt, and a close of the session. No time in a test.
- [ ] No connect limit and no number in this repository.
- [ ] Docs. The full `swift test` is green. #no-made-up-limits
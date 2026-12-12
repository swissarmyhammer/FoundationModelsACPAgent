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
position_column: todo
position_ordinal: '9780'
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
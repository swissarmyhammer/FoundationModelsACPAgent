---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fvas75xyx7n55w1qnvs6p1
  text: 'TRIAGE 2026-12-10: READY — Multitool (our pin tracks its main) has the new rules: `backoffExhausted(... reason)` in `BackoffPolicy.swift:161` and the `.faulted` state in `MCPServerIdentity.swift:57`. Not done on origin/main: the false comment is still at `Tools/MCPComposition.swift:912` ("`MCPServer.connect(via:)` does not read the cancel of its task"), and no test for a replaced connect or the fault after the last timeout. Do it after watcher/one merges (its `MCPSessionConnections` work touches `MCPComposition.swift`). Also covers the open `ConnectFailureReason` item of ^85vyvwt.'
  timestamp: 2026-12-10T11:27:33.093559+00:00
- actor: wballard
  id: 01m9n3trb9adk78gtw5j3wyx08
  text: 'Lane settings (2026-12-12): picked up in worktree FoundationModelsACPAgent-settings (branch lane/settings, from main 7fc77ca7).'
  timestamp: 2026-12-12T12:32:17.257391+00:00
- actor: wballard
  id: 01m9nz7dcx69yxh23105g6cdhh
  text: 'Lane mcpset: the open item (state .faulted after the last timeout) is obsolete. The connect time limit and every timeout of ours are gone (qrhr10r): the agent calls MCPServer.connect(via:) with one attempt and no backoff policy, so no attempt can time out and the state after a failed connect is .faulted then disconnected by our cleanup. The comment at connectUntilCancelled was corrected earlier (0b084eeb) and the replaced-connect test exists (MCPConnectReplacedTests; new: MCPConnectEndTests.aDisconnectOfAServerThatConnectsEndsItsConnectAsReplaced). Closed with that reason.'
  timestamp: 2026-12-12T20:31:03.581739+00:00
- actor: wballard
  id: 01m9qgdbcpk7xp7kgrd0fchmq2
  text: 'PARTLY LANDED on main: 0b084eeb. Comment at connectUntilCancelled corrected. A replaced connect (disconnect or newer connect) is no longer connectCancelled: connectUntilCancelled reads Task.isCancelled and throws MCPCompositionError.connectReplaced (own FailureReason). MCPConnectReplacedTests. LEFT OPEN: the status report showing the fault after the last timeout; our own timer ends the connect as disconnected, so do that test with qrhr10r when the timer goes away.'
  timestamp: 2026-12-13T10:50:38.358924+00:00
position_column: done
position_ordinal: ffffffffffb280
title: The MCP connect uses the new cancel and fault rules of Multitool
---
## Why
Multitool `main` 6ae0fffc changed the connect of an MCP server (coordinator, 2026-12-06; its ^k02053s). This card goes with our next Multitool pin move after the common move. The common move keeps 73c22ce3.

## Facts
- A connect obeys a cancel of its caller, and the caller gets `CancellationError` at once.
- A connect that a `disconnect()` or a newer connect replaced always throws `CancellationError`. The caller reads `Task.isCancelled` to know if it was its own cancel.
- `backoffExhausted` has a new associated value `reason`. We have no pattern of it in Sources, Tests or IntegrationTests (searched at 204d3b04). We match `connectAttemptTimedOut` (`Tools/MCPComposition.swift:228`), which did not change.
- A second step comes: the state is `.faulted` after the last timeout, not `.connecting` with no end.

## Work
- [ ] The comment at `connectUntilCancelled` (`Tools/MCPComposition.swift:915`) says that `MCPServer.connect(via:)` does not read the cancel of its task. This is not true any more: correct the comment. The code stays.
- [ ] Check that a replaced connect does not show as "the user cancelled" (`connectCancelled`): read `Task.isCancelled`. Test it.
- [ ] With the second step: the status report of a server shows the fault after the last timeout. Test it.
- [ ] The full `swift test` is green.
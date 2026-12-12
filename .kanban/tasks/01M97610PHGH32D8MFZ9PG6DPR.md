---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fvas75xyx7n55w1qnvs6p1
  text: 'TRIAGE 2026-12-10: READY — Multitool (our pin tracks its main) has the new rules: `backoffExhausted(... reason)` in `BackoffPolicy.swift:161` and the `.faulted` state in `MCPServerIdentity.swift:57`. Not done on origin/main: the false comment is still at `Tools/MCPComposition.swift:912` ("`MCPServer.connect(via:)` does not read the cancel of its task"), and no test for a replaced connect or the fault after the last timeout. Do it after watcher/one merges (its `MCPSessionConnections` work touches `MCPComposition.swift`). Also covers the open `ConnectFailureReason` item of ^85vyvwt.'
  timestamp: 2026-12-10T11:27:33.093559+00:00
position_column: todo
position_ordinal: a280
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
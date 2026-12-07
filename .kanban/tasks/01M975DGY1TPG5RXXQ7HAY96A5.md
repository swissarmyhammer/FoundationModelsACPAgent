---
assignees:
- claude-code
position_column: todo
position_ordinal: a080
title: A client stops to get the changes of a session that another client took
---
## Why
Security. A `changes` subscription of an external client gets its access at the start. When another client takes the session later, the first client can still get its changes. Multitool corrects this with a new protocol (coordinator, 2026-12-06; the commit passed its third security review). With no source from the host, an external client has the same access as today, so we must give the source to get the complete correction.

## Waits for
The Multitool commit id and the exact signatures. The coordinator sends them.

## Facts
- `SessionAccessSource` has one function, `sessions(ofClient:) -> Set<String>`. It is the parameter `accessSource:` (default nil) of `SessionsTool.init`, `SessionsGraph.endpoint(of:...)`, `SnapshotsGraph.init` and `SnapshotsCapability.init`.
- Our places: `Agent/AgentHooks.swift:138` and `:147`, and `Tools/ToolCatalog.swift:658`, with each call of `SessionsGraph.endpoint`.
- `Agent/ConnectionTable.swift` has the value: `viewer(of:)` (line 420) and `sessions(in:of:)` (line 438).
- In the same commit, `owner` of a snapshot becomes `ID`. It is null for an external client that cannot see the session.
- A later change of Extras and Multitool: the number of kept changes for each session in a change feed becomes a required parameter of the host. Give 1024 for now, with a comment that the number has no source and is a question to the user.

## Work
- [ ] `ConnectionTable` is the source, and we give it at EACH of the places. Use the same rule as `viewer(of:)`, so there is one rule and not two. A connection that closed, or that is not known, gets the empty set.
- [ ] Tests, for `sessions` and for `snapshots`: client A subscribes, client B takes the session, a change comes, and A gets nothing. B gets it. The app itself still sees each session. Also for a child session, whose access comes from its parent.
- [ ] Each test must fail when one place does not give the source.
- [ ] The full `swift test` is green. #security
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m978jcmxpvq4pz7bd5ks67nc
  text: |-
    The exact rule (coordinator, 2026-12-06): no access gets wider or narrower in this work. `sessions(ofClient:)` gives what the table has today: the sessions that the client owns, and the sessions that it started. The started-by record stays after a take. So this replaces the test text in the description:
    - [ ] Client A OWNS a session by `session/resume` and did not start it. Client B takes it. A gets no more changes.
    - [ ] Client A STARTED a session. Client B takes it. A still sees it and still gets its changes.
    - [ ] A connection that closed gets the empty set: `remove` frees its owned sessions, but its started-by record stays in the table. Check that the record of a closed connection gives no access to a new connection with the same id (`ConnectionId.make(for:)` can give an id from the connection info).
  timestamp: 2026-12-07T03:25:43.965066+00:00
- actor: claude-code
  id: 01m978mchbmhrdkyg00wfrpewr
  text: |-
    This card is necessary, not optional (coordinator, 2026-12-06). Without `accessSource`, a subscription of `sessions` and `snapshots` keeps the access of its start, so a client that lost a session by a take still gets its changes. This is so on `main` today.

    The contract (TestudoApp 28b040e2): a client that loses a session gets no more changes of it, and no event for the loss. Its next call gives the same answer as for a session that does not exist. The host must give the endpoint the access of each client as it is now.

    The coordinator also asks about our own streams outside of GraphQL: after a take, the old owner must get no more `session/update` of that session and of its sub agents, and no permission request. A read of these paths runs now. The result goes to the coordinator before any code.
  timestamp: 2026-12-07T03:26:49.387941+00:00
- actor: claude-code
  id: 01m98awp3yrcp8n2v5z6rcz1wh
  text: |-
    The API is on Multitool `main` ffedd331 (coordinator, 2026-12-07; 3931 tests). All parameters have defaults, so no build breaks. It needs Extras de9e760 or later, and comes with our next Multitool pin move: step 3 (^zjbkcwk), because Multitool `main` also needs the new registry.
    - `public protocol SessionAccessSource: Sendable { func sessions(ofClient clientID: String) -> Set<String> }`.
    - `SessionsTool.init(directory:exporter:searcher:sharer:externalSessionHost:messageSource:accessSource:)` and `SessionsGraph.endpoint(of:...)`: `accessSource: (any SessionAccessSource)? = nil`, the last parameter.
    - `SnapshotsGraph.init` and `SnapshotsCapability.init(store:sessionKey:hostSession:storeOwner:accessSource:directory:)`: `accessSource: ... = nil, directory: (any SessionDirectory)? = nil`. Give the SAME directory to each endpoint and capability over one store.
    - The owner of a checkpoint is nullable: null for a hidden owner or a failed directory.
    - [ ] Give `accessSource` to `sessions` AND to `snapshots` at each place (`Agent/AgentHooks.swift:138`, `:147`, `Tools/ToolCatalog.swift:658`, each `SessionsGraph.endpoint`). Without it, a subscription keeps the access of its start.
    - The rule of the set: owned, and started-by (it stays after a take).
  timestamp: 2026-12-07T13:25:32.926375+00:00
- actor: claude-code
  id: 01m98f626j8x87t1v7dj33ww3p
  text: |-
    Where step 3 stopped (pause of the user, 2026-12-07 08:40 CST):
    - Branch `step3-multitool` in /private/tmp/claude-501/s/005059072056/scratchpad/wt-folder, from 68582cb2. No commit and no code change yet.
    - Pins in the worktree: Multitool a95e3a06, Extras 6019426, swift-sdk 0286fc26, Router e82be3df, registry 6514a953. The resolve moved no other pin.
    - First build: Sources compile. One test does not compile: `TerminalStreamTests.swift:664` gives "extra argument 'maxSize' in call" (an API of the shell output store of Multitool changed).
    - Not started: the access source of this card (`ConnectionTable` as `SessionAccessSource` at `AgentHooks.swift` makeEndpoint/makeCapability and `ToolCatalog.makeSessionsTool`, with the same `directory`), the four shell tests and the doctor count of `output/`, the MCP connect card, and the gated HTTP test.
  timestamp: 2026-12-07T14:40:34.514586+00:00
- actor: claude-code
  id: 01m98yf5j3kpve6dv79e7mxpn8
  text: |-
    ### Done (2026-12-07, second Mac)
    Pushed `main` 4db28934..13362829 with Multitool a95e3a06, Extras ef3ec29, Router e678ef3d, registry 6514a953, swift-sdk 0286fc26 (Package.resolved is local; these are the tested pins).
    - 41e0b3f6: `ConnectionTable` is the `SessionAccessSource` (owned ∪ started-by; a connection with no row has the empty set). Given with the ONE session directory to the agent `snapshots` endpoint (`RoutedACPAgent`), to the `snapshots` capability of each session and to the `sessions` tool of each session (`CatalogContext.sessionAccessSource`).
    - Tests `SessionAccessSourceTests`: 3 rule tests of the table; 2 over the real tunnel (sessions, snapshots) with no timer (markers of a session the client still sees, before and after the change of the lost session). RED proven: with the source taken out of the two places that a client reaches, both fail.
    - Owners in the tunnel tests come from `ConnectionTable.take` (the call that a resume makes): an external `session/resume` in the stub harness was refused by the recorded-cwd check (no recording), which is not the subject.
    - The capability place is reached only by the model's tool (no viewer); it gets the source and the directory for one rule over one store.
    Full run under lldb: 3425 tests in 369 suites, status 0. Review `4db28934..41e0b3f6`: 1 finding (a test helper copy) corrected in 23a38b40; 5 refuted.
  timestamp: 2026-12-07T19:07:41.507960+00:00
position_column: done
position_ordinal: ffffffff8480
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
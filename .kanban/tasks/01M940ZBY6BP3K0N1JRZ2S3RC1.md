---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9417b2qwfhgrw000pyzhat5
  text: |-
    Research:
    - Package.resolved is in .gitignore. The pin update is `swift package update FoundationModelsCodeContext` (main is a2e2ca6). Package.swift tracks the branch `main`, thus it does not change.
    - `ToolCatalog.composeCodeContext` acquires the lease only when `childProcessOptions(of:in:)` gives options (open mode and section on). The lease is in `SessionSurface.codeContextLease`, and `SessionSurface.shutdown()` releases it. Thus the endpoint is made from that lease in `composeSurface`, and the surface keeps it in a new `codeContextEndpoint`. `graphQLEndpoints` adds it, as it adds `rulesEndpoint`.
    - `CodeContextGraph.symbols(path:)` reads the index store (`SymbolOps.listSymbols`), thus a test must call `waitForFirstIndexPass()` on the context first.
    - The stub defaults layer turns the code context off. A test turns it on in the project layer `<cwd>/.coding/config.yaml`.
  timestamp: 2026-12-05T21:19:38.583580+00:00
- actor: claude-code
  id: 01m9444mdjgp2gcxzvs457pwft
  text: |-
    Implementation done:
    - Package.resolved (gitignored): FoundationModelsCodeContext to a2e2ca6. The local file was old, thus main did not compile (`SessionEvent.ruleDenied`, `OperationEventKind.ruleDenial`). Router, Extras, ACP, ACPClient, Agents, Cluster, Kanban, Multitool moved to their main heads too. Package.swift does not change (each family package tracks `main`).
    - `SessionSurface.codeContextEndpoint: CodeContextGraph?`. `composeSurface` makes it from `built.codeContextLease`, before the surface refresher starts. The lease exists only in the `open` mode with the section on (`childProcessOptions(of:in:)`). `rebuilt` keeps the endpoint, and `graphQLEndpoints` adds it after `rulesEndpoint`. `shutdown()` releases the lease, as before.
    - Tests: new file CodeContextEndpointTests (4 tests). RED: the 2 positive tests failed on their expectation. GREEN: 4/4 pass.
    - README tool table: the codeContext row names the endpoint.

    Blocker: the full `swift test` does not end. It hangs in 7 external session suites. The baseline also hangs (stash of my source changes, same pins). New task ^npefbgv records it. With those 7 suites skipped: 3073 tests in 334 suites pass, 1 known issue. `swift build --build-tests`: Build complete!, zero compiler warnings.
  timestamp: 2026-12-05T22:10:35.570394+00:00
- actor: claude-code
  id: 01m9444qdshx4q41w50x9548qx
  text: |-
    ### implement — stuck
    - evidence: 4 files — Sources/FoundationModelsACPAgent/Tools/ToolCatalog.swift, Sources/FoundationModelsACPAgent/Agent/GraphQLTunnel.swift, Tests/FoundationModelsACPAgentTests/CodeContextEndpointTests.swift (new), README.md; plus the gitignored Package.resolved. CodeContextEndpointTests 4/4 pass. Full swift test with 7 suites skipped: 3073 tests pass. The full run without skips hangs, on the baseline too (^npefbgv).
    - next: a person decides whether the hang of ^npefbgv blocks this card, or whether review can start.
  timestamp: 2026-12-05T22:10:38.649560+00:00
- actor: claude-code
  id: 01m9445n13mpztc3hf01fv8w5v
  text: |-
    ### finish iteration 1 — stuck
    - implement: stuck — 4 files changed; CodeContextEndpointTests 4/4 pass; full swift test hangs in 7 external session suites, also on the baseline (^npefbgv)
    - test: not run (the full run is not green)
    - commit: none
    - review: not run
    - next: a person decides whether ^npefbgv blocks this card. The changes stay uncommitted in the working tree.
  timestamp: 2026-12-05T22:11:08.963739+00:00
position_column: doing
position_ordinal: '8280'
title: Mount the codeContext endpoint of FoundationModelsCodeContext in the tunnel (open tool mode)
---
## Why
TestudoApp card ^e0jx9rg (code intelligence in the File inspector, OpenTestudo only). The Testudo CodeContextLibrary needs hover, definition and symbols of a file. ACPAgent main (fbb4e37f) does not mount the `codeContext` GraphQL endpoint.

## Upstream
FoundationModelsCodeContext a2e2ca6 adds `CodeContextGraph` (`Sources/FoundationModelsCodeContext/GraphQL/CodeContextGraph.swift`). Name `codeContext`, scope `.sessionFolder`, read-only. Queries: `hover(path:line:column:)`, `definition(path:line:column:)`, `symbols(path:)`, `cursor`; subscription `changes(after:)`. Init: `CodeContextGraph(context: CodeContext<Connection>)`.

## Change
- [ ] Update the FoundationModelsCodeContext pin to a2e2ca6 or newer.
- [ ] In the session composition, make one `CodeContextGraph` over the `CodeContext` of the session working folder. Use the lease of `CodeContextLeases` (`Sources/FoundationModelsACPAgent/Tools/CodeContextLease.swift`), so that the endpoint and the `codeContext` tool share one context and one index.
- [ ] Make the endpoint only when the tool mode is `open` and the `tools.codeContext` section is on (the same rule as `ToolCatalog.childProcessOptions(of:in:)`). In `sandboxed` mode, or with the section off, the session has no `codeContext` endpoint.
- [ ] Give the endpoint to the GraphQL tunnel through the session surface, as the `rules` endpoint does (^gpwgn1z, fbb4e37f).
- [ ] The lease ends when the session ends.
- [ ] Tests: in `open` mode `_sah/graphql/endpoints` lists `codeContext` for the session, and `symbols(path:)` on a file of the folder gives its symbols; in `sandboxed` mode and with the section off, the endpoint is absent.
- [ ] `swift build --build-tests` has zero warnings. The full `swift test` is green.

## Notify
Send the sha on main to the session testudoapp-d2.
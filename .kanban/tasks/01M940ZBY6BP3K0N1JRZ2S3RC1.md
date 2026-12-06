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
- actor: claude-code
  id: 01m95p05vyhykmvhprqzz9x61w
  text: |-
    ### review — findings
    - evidence: review sha d95f9ad7~1..d95f9ad7; counts findings 1, confirmed 1, refuted 1; Tests/FoundationModelsACPAgentTests/CodeContextEndpointTests.swift:120 (reuse/reuse)
    - next: Implement the finding in the 2026-12-06 06:38 Review Findings section. Then do the review again.
  timestamp: 2026-12-06T12:41:58.398393+00:00
- actor: claude-code
  id: 01m95p0qyns44cf0jrth0z2psb
  text: |-
    ### finish iteration 2 — findings
    - implement: changed (iteration 1 work, unblocked by ^npefbgv b4432e11)
    - test: green — swift test --skip-build, 3154 tests, 0 failed
    - commit: d95f9ad7
    - review: findings — Tests/FoundationModelsACPAgentTests/CodeContextEndpointTests.swift:120 (reuse/reuse)
  timestamp: 2026-12-06T12:42:16.917077+00:00
- actor: claude-code
  id: 01m95p7mfsx928543q40zdt463
  text: |-
    Finding (reuse/reuse, CodeContextEndpointTests.swift:120) done:
    - New test support type `DeviceSessionFixture` (Tests/FoundationModelsACPAgentTestSupport/DeviceSessionFixture.swift). `make(label:mode:userDirectory:projectYAML:files:)` writes the project config and the files of the working folder, makes the stub agent (the sandbox probe agrees with the mode), binds a recording harness, initializes and opens one session. It gives `harness`, `sessionId`, `workingDirectory` and `agent`.
    - CodeContextFixture keeps only the endpoint parts (endpointNames, waitForFirstIndexPass, execute) and calls the helper.
    - RulesFixture (RulesEndpointTests) and WatchFixture (AgentCatalogWatchTests) did exactly the same steps, thus they call the helper too (with `userDirectory`). WatchFixture's working folder label changes from `-repo` to `-cwd`; no test reads the label.
    - Not moved: TunnelFixture (GraphQLTunnelTests, two connections, host tool) and KanbanFixture (SessionToolFactoryTests, many sessions). Their setup is different.
    - The support target needs `import FoundationModelsExtras` for `ToolMode`.
    - The `## Change` subtasks are ticked: the pin is a2e2ca6 (Package.resolved), and the full swift test was green with 3154 tests at d95f9ad7.
  timestamp: 2026-12-06T12:46:02.745884+00:00
- actor: claude-code
  id: 01m95p7q64cze0qr8r0z1gqp1d
  text: |-
    ### implement — changed
    - evidence: 4 files — Tests/FoundationModelsACPAgentTestSupport/DeviceSessionFixture.swift (new), Tests/FoundationModelsACPAgentTests/CodeContextEndpointTests.swift, Tests/FoundationModelsACPAgentTests/RulesEndpointTests.swift, Tests/FoundationModelsACPAgentTests/AgentCatalogWatchTests.swift. `swift build --build-tests`: Build complete!, zero compiler warnings. `swift test --skip-build --filter "CodeContextEndpointTests|RulesEndpointTests|AgentCatalogWatchTests"`: 15 tests in 3 suites pass.
    - next: the full swift test, then review.
  timestamp: 2026-12-06T12:46:05.508938+00:00
- actor: claude-code
  id: 01m95pwzjgh03bykcrtgw9mvge
  text: |-
    ### review — clean
    - evidence: review sha 9435fc4c~1..9435fc4c — 0 findings (attempted 7, failed 0). The prior item reuse/reuse at CodeContextEndpointTests.swift:120 is checked.
    - next: The task is in done. Send the sha on main to the session testudoapp-d2 (Notify section).
  timestamp: 2026-12-06T12:57:42.224384+00:00
- actor: claude-code
  id: 01m95pxqv04rcxkeqg7z22nx1m
  text: |-
    ### finish iteration 3 — clean
    - implement: changed — DeviceSessionFixture shared by the endpoint fixtures (finding reuse/reuse)
    - test: green — swift test --skip-build, 3154 tests (after ShellCompositionTests fix ae5c98ee, ^wt1ads5)
    - commit: 9435fc4c
    - review: clean — 0 findings; task in done
  timestamp: 2026-12-06T12:58:07.072635+00:00
position_column: done
position_ordinal: ffffffde80
title: Mount the codeContext endpoint of FoundationModelsCodeContext in the tunnel (open tool mode)
---
## Why
TestudoApp card ^e0jx9rg (code intelligence in the File inspector, OpenTestudo only). The Testudo CodeContextLibrary needs hover, definition and symbols of a file. ACPAgent main (fbb4e37f) does not mount the `codeContext` GraphQL endpoint.

## Upstream
FoundationModelsCodeContext a2e2ca6 adds `CodeContextGraph` (`Sources/FoundationModelsCodeContext/GraphQL/CodeContextGraph.swift`). Name `codeContext`, scope `.sessionFolder`, read-only. Queries: `hover(path:line:column:)`, `definition(path:line:column:)`, `symbols(path:)`, `cursor`; subscription `changes(after:)`. Init: `CodeContextGraph(context: CodeContext<Connection>)`.

## Change
- [x] Update the FoundationModelsCodeContext pin to a2e2ca6 or newer.
- [x] In the session composition, make one `CodeContextGraph` over the `CodeContext` of the session working folder. Use the lease of `CodeContextLeases` (`Sources/FoundationModelsACPAgent/Tools/CodeContextLease.swift`), so that the endpoint and the `codeContext` tool share one context and one index.
- [x] Make the endpoint only when the tool mode is `open` and the `tools.codeContext` section is on (the same rule as `ToolCatalog.childProcessOptions(of:in:)`). In `sandboxed` mode, or with the section off, the session has no `codeContext` endpoint.
- [x] Give the endpoint to the GraphQL tunnel through the session surface, as the `rules` endpoint does (^gpwgn1z, fbb4e37f).
- [x] The lease ends when the session ends.
- [x] Tests: in `open` mode `_sah/graphql/endpoints` lists `codeContext` for the session, and `symbols(path:)` on a file of the folder gives its symbols; in `sandboxed` mode and with the section off, the endpoint is absent.
- [x] `swift build --build-tests` has zero warnings. The full `swift test` is green.

## Notify
Send the sha on main to the session testudoapp-d2.

## Review Findings (2026-12-06 06:38)

> Scope: `review sha d95f9ad7~1..d95f9ad7` — reviewed the diffs only — lines this change added or modified. 3 file(s) reviewed, 3 not reviewed.

> 2 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 2 file(s)

> 1 file(s) not reviewed — no validator matched:
> - `README.md` — no validator matches this file

- [x] `Tests/FoundationModelsACPAgentTests/CodeContextEndpointTests.swift:120` `reuse/reuse` — CodeContextFixture.make re-implements the agent, connection and session setup that other test fixtures already perform. It repeats the same steps: write the project config, make a stub agent, make a recording harness, initialize, and open a new session. Each copy can drift from the others when the harness API changes. Move the shared agent, harness and session setup into one helper in the test support target, parameterized by label, mode, project YAML and files. Keep only the code CodeContextFixture adds (the endpoint-specific parts) in this file, and have CodeContextFixture call the shared helper.

---
comments:
- actor: wballard
  id: 01m937ze17rpbg8p4674whjsbt
  text: |-
    Research:
    - RulesGraph(book:checker:) takes checker: RuleChecker? = nil. Thus no RuleChecker is necessary. The checks query stays empty.
    - Session endpoints reach the tunnel through SessionSurface.graphQLEndpoints. The surface gets the rules endpoint, so no model tool (RulesTool) is necessary.
    - The session id does not exist when composeSession makes the surface. The book key is the session tag (SessionToolContext.sessionTag), the per-session key of the composition. The key only goes into check fingerprints and audit records, and nothing checks yet.
    - Discovery: RuleRegistryOptions.projectFolders comes from the process stack, not from RuleBookContext.workingFolder. With one registry for each process, the project layer is <process cwd>/.agents/rules/, not <session cwd>/.agents/rules/. A per-session project layer needs a change in FoundationModelsRules.
    - Discovery: with the rooted home of the tests, the user rules folder is Rules/ next to the synced root. Many fixtures put the synced root directly in the test run folder, thus they share one Rules/ folder. The new tests put the synced root one level down.
  timestamp: 2026-12-05T13:58:25.063145+00:00
- actor: wballard
  id: 01m938medktw2dnrz9kysfxwwc
  text: |-
    ### implement — changed
    - evidence: swift test --filter RulesEndpointTests: RED 4 failed (no rules endpoint), GREEN 4 passed. Related suites (GraphQLTunnel, SessionAgentTools, ToolCatalog, ComposedSessionEndpoints, SessionToolFactory, RulesEndpoint, resume, replay-only): 170 tests passed. No warning in the sources of this package. Files: Package.swift, Sources/FoundationModelsACPAgent/Agent/AgentRules.swift, RoutedACPAgent.swift, Tools/ToolCatalog.swift, Agent/GraphQLTunnel.swift, Agent/SessionSetup.swift, Configuration/SettingsFolders.swift, Tests/FoundationModelsACPAgentTests/RulesEndpointTests.swift
    - next: review
  timestamp: 2026-12-05T14:09:53.587422+00:00
- actor: claude-code
  id: 01m95qapa6jwxsmfy154z1fkgr
  text: |-
    ### review — findings
    - evidence: review sha fbb4e37f~1..fbb4e37f — 2 findings (2 confirmed, 2 refuted): Tests/FoundationModelsACPAgentTests/RulesEndpointTests.swift:104, Tests/FoundationModelsACPAgentTests/RulesEndpointTests.swift:160. No finding asks for RulesTool, so no finding belongs to ^vj1rgsz.
    - next: implement the 2 unchecked items of "Review Findings (2026-12-06 07:02)". The task stays in review.
  timestamp: 2026-12-06T13:05:11.494094+00:00
- actor: claude-code
  id: 01m95qbbg0d65c37drbay55es6
  text: |-
    ### finish iteration 1 — findings
    - implement: (code from fbb4e37f, already on main)
    - test: green — swift test --skip-build, 3154 tests at 4e1084f1
    - commit: fbb4e37f
    - review: findings — Tests/FoundationModelsACPAgentTests/RulesEndpointTests.swift:104, Tests/FoundationModelsACPAgentTests/RulesEndpointTests.swift:160 (reuse/reuse)
    - next: implement the findings after the ^vj1rgsz branch merges, because ^vj1rgsz also changes RulesEndpointTests.swift.
  timestamp: 2026-12-06T13:05:33.184693+00:00
- actor: claude-code
  id: 01m95rbfde6phbpkhjs6qx2mtp
  text: |-
    Research for the review findings (at e89fb982):
    - The `_sah/graphql/execute` wrapper has 5 copies: RulesFixture.execute, GraphQLTunnelTests.execute(on:...), CodeContextFixture.execute (CodeContextEndpointTests), WatchFixture.execute (AgentCatalogWatchTests), and tunnelWrite (SessionToolFactoryTests).
    - The `_sah/graphql/subscribe` wrapper has the same cause: copies in RulesFixture.subscribe, GraphQLTunnelTests.subscribe(on:...) and one inline call in AgentCatalogWatchTests.addedIDs.
    - The result readers have the same cause: errorCodes(of:) in RulesEndpointTests and GraphQLTunnelTests; cursor(of:) in RulesEndpointTests and GraphQLTunnelTests, and one inline read in AgentCatalogWatchTests.
    - Plan: `AgentClientHarness.execute(endpoint:sessionId:query:variables:)` and `subscribe(id:endpoint:sessionId:query:variables:)` in the test support target; `SAH.GraphQL.ExecutionResult.errorCodes` and `.cursor` next to jsonObject/jsonString (the swift rule "a function belongs to a type" forbids a new top-level func).
  timestamp: 2026-12-06T13:23:05.774278+00:00
- actor: claude-code
  id: 01m95rhc81cz61c8kk7021thvz
  text: |-
    ### implement — changed
    - evidence: swift build --build-tests: "Build complete!", zero warnings from Sources/Tests (one SwiftPM build-system warning about the mlx-swift_Cmlx bundle only). swift test --skip-build --filter RulesEndpointTests|GraphQLTunnelTests|CodeContextEndpointTests|AgentCatalogWatchTests|SessionToolFactoryTests: 46 tests in 5 suites passed. Files: Tests/FoundationModelsACPAgentTestSupport/GraphQLTunnelCalls.swift (new: AgentClientHarness.execute(endpoint:sessionId:query:variables:) and subscribe(id:endpoint:sessionId:query:variables:)), Tests/FoundationModelsACPAgentTests/Support/ProjectionTestSupport.swift (SAH.GraphQL.ExecutionResult.errorCodes and .cursor), RulesEndpointTests.swift, GraphQLTunnelTests.swift, CodeContextEndpointTests.swift, AgentCatalogWatchTests.swift, SessionToolFactoryTests.swift.
    - The wire wrappers now have one copy. GraphQLTunnelTests calls the harness methods directly; its static execute, subscribe, errorCodes and cursor helpers are gone. The subscribe wrapper and the cursor reader had the same cause, so they moved too. Not one ^wt1ads5 file changed.
    - Both findings of "Review Findings (2026-12-06 07:02)" are checked.
    - next: review
  timestamp: 2026-12-06T13:26:19.137330+00:00
- actor: claude-code
  id: 01m95wckrb8dk3d1hwp7a70aeb
  text: |-
    ### review — clean
    - evidence: review sha 4ae2cdfd~1..4ae2cdfd — 0 findings (7 files attempted, 0 failed). The two earlier findings (reuse/reuse at RulesEndpointTests.swift:104 and :160) are checked.
    - next: none. The task moves to done.
  timestamp: 2026-12-06T14:33:37.291538+00:00
- actor: claude-code
  id: 01m95wd762bwbr97e3pachc59j
  text: |-
    ### finish iteration 2 — clean
    - implement: changed — shared GraphQL tunnel call helper (GraphQLTunnelCalls.swift), errorCodes and cursor on ExecutionResult
    - test: green — full swift test --skip-build two times, 3162 tests each
    - commit: 4ae2cdfd (fd9e3ffb before the rebase)
    - review: clean — 0 new findings, both prior findings checked; task in done
  timestamp: 2026-12-06T14:33:57.186426+00:00
position_column: done
position_ordinal: ffffffe180
title: Mount the rules endpoint of FoundationModelsRules in the tunnel (rule file editor)
---
## What
The app needs a rule FILE EDITOR now: list, show, add, change, disable and remove rule files through the `rules` GraphQL endpoint of FoundationModelsRules (main 1ffa844 or newer). The endpoint must reach the GraphQL tunnel of the app, as the `skills` and `snapshots` endpoints do.

User words: "i just need the fucking editors", and rules checking "is a later phase".

## Scope
- One `RuleRegistry` for each agent process: `RuleRegistryOptions(stack: SettingsFolders.stack(for: .rules, workingDirectory:), agentRulesDirectoryName: "_rules", hostBundleID:, watch: true)`. `load()` at the start.
- For each session: `ruleBook(for: RuleBookContext(sessionKey:workingFolder:agent:))` and `RulesGraph(book:checker: nil)`. The session surface gives the endpoint to the tunnel.

## Out of scope (ACPA-2, a later phase)
- No check point in `runCode`. No judge call. No denial relay. No `RuleChecker` with a model. No risk assessor goes to Multitool.

## Acceptance Criteria
- [x] Through the tunnel, `query { cursor rules { id layer { name } locked } }` gives the built-in rules.
- [x] `addRule` writes a rule file in the user layer.
- [x] `updateRule(enabled: false)` disables a rule.
- [x] A mutation on a locked (built-in) rule gives `RULE_READ_ONLY`.
- [x] `swift build --build-tests` has zero warnings. The related tests pass.

## Review Findings (2026-12-06 07:02)

> Scope: `review sha fbb4e37f~1..fbb4e37f` — reviewed the diffs only — lines this change added or modified. 8 file(s) reviewed, 2 not reviewed.

> 2 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 2 file(s)

- [x] `Tests/FoundationModelsACPAgentTests/RulesEndpointTests.swift:104` `reuse/reuse` — The `errorCodes` helper reimplements an existing helper with the same body and purpose. A second copy will drift when the error shape changes. Move `errorCodes` into a shared test support file (for example next to `jsonObject` and `jsonString`) and call it from both `RulesEndpointTests` and `GraphQLTunnelTests`.
- [x] `Tests/FoundationModelsACPAgentTests/RulesEndpointTests.swift:160` `reuse/reuse` — `RulesFixture.execute` repeats the `_sah/graphql/execute` wrapper that other test fixtures already write. Each copy must be kept in step with the wire call. Add one shared `execute(endpoint:sessionId:query:variables:)` helper in the test support target and have each fixture call it with its endpoint name.

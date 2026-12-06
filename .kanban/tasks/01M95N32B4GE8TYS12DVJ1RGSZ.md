---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m95n3s19kcw29me136nbc1eh
  text: 'Blocker (2026-12-06, from testudoapp-4e): the RulesTool remove and enable operations have not started. The session foundationmodelsrules-2b is gone, and testudoapp-4e asked the user to start a Rules session again. testudoapp-4e sends the sha when it is on main. Do not start this card before that sha.'
  timestamp: 2026-12-06T12:26:27.753389+00:00
- actor: claude-code
  id: 01m95njvknb9q2spkzxxhk9zt2
  text: 'Upstream is ready (2026-12-06, from foundationmodelsrules-a2): FoundationModelsRules RULES-22 is on main and pushed. Code commit 0300860, head of main 2c59607. `RulesTool` has the new operations `enable rule` and `remove rule`, each with the parameter `id` (the full rule id). `enable rule` answers `{ rule, notice }`. `remove rule` moves the rule file to the Trash through `RuleEditor.delete` and answers `{ id, notice }`. A built-in rule gives `RuleEditError.readOnly`. The `rules` endpoint sends a change on `changes` after each operation. Both mount with `ToolMount(mode: .runToCompletion)`. The upstream blocker is gone. The card still comes after ^npefbgv and ^z2s3rc1.'
  timestamp: 2026-12-06T12:34:41.909794+00:00
- actor: claude-code
  id: 01m95qh5t030ynq43tq0g58v8j
  text: |-
    Research (implement, worktree agent-a6c670f697847b7a4, base origin/main 4e1084f1):
    - The one maker of the rules endpoint is `RoutedACPAgent.makeRulesEndpoint` in `Agent/AgentRules.swift`. The one caller is the session composition in `Agent/SessionSetup.swift`: `fullSurface.applying(agent:).mounting(rules:)`.
    - `SessionSurface.graphQLEndpoints` (`GraphQLTunnel.swift`) adds `rulesEndpoint` by hand after the tool and registry endpoints.
    - `ToolCatalog.endpointToolNames` already holds `"rules"` (D90 (c)), with the note "`rules` is not mounted yet (ACPA-9)". Thus `applying(agent:)` keeps a `rules` tool, and the `tools:`/`disallowedTools:` keys of an agent cannot remove it.
    - Upstream `RulesTool` (FoundationModelsRules 2c59607) holds its `RulesGraph` as `graph` and gives it as its one endpoint. Each write operation calls `graph.syncChanges()`, thus a tool call gives a change on the `changes` subscription of the same endpoint.
    - Plan: make the rule book of the session, mount `RulesTool(book:checker: nil)` on the surface before `applying(agent:)`, and delete `rulesEndpoint`, `mounting(rules:)`, `rebuilt(...rulesEndpoint:)` and the hand entry in `graphQLEndpoints`.
  timestamp: 2026-12-06T13:08:43.968161+00:00
- actor: claude-code
  id: 01m95r6xn16m0kk03mfggkykfe
  text: |-
    ### implement — changed
    - evidence: commit e89fb982 on branch worktree-agent-a6c670f697847b7a4 (worktree .claude/worktrees/agent-a6c670f697847b7a4, base origin/main 4e1084f1, FoundationModelsRules resolved at 2c596074). 6 files: Agent/AgentRules.swift, Agent/GraphQLTunnel.swift, Agent/SessionSetup.swift, RoutedACPAgent.swift, Tools/ToolCatalog.swift, Tests/RulesEndpointTests.swift. `swift build --build-tests`: Build complete, zero warnings from Sources/Tests. RED: 2 of 7 RulesEndpointTests failed (no `rules` tool). GREEN: RulesEndpointTests 7/7 pass. Near suites (GraphQLTunnel, ToolCatalog, SessionAgentTools, ToolMode, AgentsTool, ComposedSessionEndpoints, MCPComposition, RunToolSelection, ResumeNestedSessions, SessionsSkillPreload, SkillsMarketplace, CodeContextEndpoint, SessionToolFactory, AgentCatalogWatch): 246 tests in 14 suites pass.
    - notes: the session composition adds the tool before `applying(agent:)`; `endpointToolNames` already held `rules` (D90 (c)), so an agent `tools:` key cannot remove it. The `initialize` test passed at RED too: it guards behavior that already existed. The import of FoundationModelsRules in GraphQLTunnel.swift went away with the hand registration.
    - open: the acceptance box for the full `swift test` stays open; it runs in the main tree after the merge. Notify testudoapp-4e with the main sha after the merge.
    - next: review
  timestamp: 2026-12-06T13:20:36.513852+00:00
- actor: claude-code
  id: 01m95vyvyptnz7sxqchy5t4ktx
  text: |-
    ### review — clean
    - evidence: review sha e89fb982~1..e89fb982; 6 files reviewed, 0 not reviewed; counts: findings 0, confirmed 0, refuted 0, attempted 7, failed 0, skipped 0. No prior Review Findings sections.
    - next: The task moved to done. Send the sha on main to the session testudoapp-4e (Notify section of the task).
  timestamp: 2026-12-06T14:26:06.934011+00:00
- actor: claude-code
  id: 01m95vzdtqga3j5dg6xnjx0x3t
  text: |-
    ### finish iteration 1 — clean
    - implement: changed — commit e89fb982 (6 files), RulesEndpointTests 7/7
    - test: green — full swift test --skip-build two times, 3162 tests each, in the main tree
    - commit: e89fb982
    - review: clean — 0 findings; task in done
    - next: push, then send the sha to testudoapp-4e
  timestamp: 2026-12-06T14:26:25.239684+00:00
depends_on:
- 01M94446H9JRPCAJMS2NPEFBGV
- 01M940ZBY6BP3K0N1JRZ2S3RC1
position_column: done
position_ordinal: ffffffe080
title: The rules endpoint comes from RulesTool, a top-level tool of each session (D75, D76, D100)
---
## Why
Testudo roadmap Step 3 (Testudo task ^chbdxpc, asked by the session testudoapp-4e): "The agent can do the same with its tools (D100)" for rule files. Cleanup rule 5: an endpoint comes from a top-level tool with `GraphQLEndpointTool`, not from a registration by hand (D75, D76). On main acfad1ed, `Agent/AgentRules.swift` makes a `RulesGraph` for each session, and `Agent/GraphQLTunnel.swift` adds it by hand ("which no tool gives"). `Tools/ToolCatalog.swift` holds `SessionSurface.rulesEndpoint` and `mounting(rules:)` (fbb4e37f, ^gpwgn1z).

## Upstream
`RulesTool` of FoundationModelsRules (`Sources/FoundationModelsRules/Tool/RulesTool.swift`, `public struct RulesTool: GraphQLEndpointTool`, `init(book:checker:)`). The remove and enable operations of `RulesTool` come from the session foundationmodelsrules-2b. Get the sha of that change before you start.

## Change
- [x] Mount `RulesTool(book:checker: nil)` as a top-level tool of each session, over the rule book of the session.
- [x] The tunnel takes the `rules` endpoint from the tool, as it does for each other `GraphQLEndpointTool`.
- [x] Remove `SessionSurface.rulesEndpoint`, `mounting(rules:)` and the registration by hand in `GraphQLTunnel.swift`.
- [x] No check point, no judge, no denial relay (Testudo Step 10).

## Acceptance
- [x] The tool list of a session has `rules`.
- [x] The endpoint list of `initialize` still has `rules`.
- [x] `RulesEndpointTests` pass.
- [x] A tool call that adds a rule shows as a change event of the endpoint.
- [ ] `swift build --build-tests` has zero warnings. The full `swift test` is green.

## Order
After ^npefbgv and ^z2s3rc1 (^z2s3rc1 changes `ToolCatalog.swift` and `GraphQLTunnel.swift` too).

## Notify
Send the sha on main to the session testudoapp-4e.
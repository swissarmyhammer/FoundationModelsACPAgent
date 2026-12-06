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
depends_on:
- 01M94446H9JRPCAJMS2NPEFBGV
- 01M940ZBY6BP3K0N1JRZ2S3RC1
position_column: todo
position_ordinal: '80'
title: The rules endpoint comes from RulesTool, a top-level tool of each session (D75, D76, D100)
---
## Why
Testudo roadmap Step 3 (Testudo task ^chbdxpc, asked by the session testudoapp-4e): "The agent can do the same with its tools (D100)" for rule files. Cleanup rule 5: an endpoint comes from a top-level tool with `GraphQLEndpointTool`, not from a registration by hand (D75, D76). On main acfad1ed, `Agent/AgentRules.swift` makes a `RulesGraph` for each session, and `Agent/GraphQLTunnel.swift` adds it by hand ("which no tool gives"). `Tools/ToolCatalog.swift` holds `SessionSurface.rulesEndpoint` and `mounting(rules:)` (fbb4e37f, ^gpwgn1z).

## Upstream
`RulesTool` of FoundationModelsRules (`Sources/FoundationModelsRules/Tool/RulesTool.swift`, `public struct RulesTool: GraphQLEndpointTool`, `init(book:checker:)`). The remove and enable operations of `RulesTool` come from the session foundationmodelsrules-2b. Get the sha of that change before you start.

## Change
- [ ] Mount `RulesTool(book:checker: nil)` as a top-level tool of each session, over the rule book of the session.
- [ ] The tunnel takes the `rules` endpoint from the tool, as it does for each other `GraphQLEndpointTool`.
- [ ] Remove `SessionSurface.rulesEndpoint`, `mounting(rules:)` and the registration by hand in `GraphQLTunnel.swift`.
- [ ] No check point, no judge, no denial relay (Testudo Step 10).

## Acceptance
- [ ] The tool list of a session has `rules`.
- [ ] The endpoint list of `initialize` still has `rules`.
- [ ] `RulesEndpointTests` pass.
- [ ] A tool call that adds a rule shows as a change event of the endpoint.
- [ ] `swift build --build-tests` has zero warnings. The full `swift test` is green.

## Order
After ^npefbgv and ^z2s3rc1 (^z2s3rc1 changes `ToolCatalog.swift` and `GraphQLTunnel.swift` too).

## Notify
Send the sha on main to the session testudoapp-4e.
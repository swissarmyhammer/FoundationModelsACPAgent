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
position_column: doing
position_ordinal: '8180'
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
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv9qx52qym0b73d1hxmsh9
  text: 'TRIAGE 2026-12-10: BLOCKED ON Multitool''s mount for a plain host tool (`withHostTool(_:noun:verb:exposure:)`; not on Multitool origin/main, only `withMCP(servers:)` is, MultiToolBuilder+Capabilities.swift:322) and the coordinator''s release of step 5. `registerHostTools` on main is unchanged.'
  timestamp: 2026-12-10T11:26:58.981528+00:00
- actor: wballard
  id: 01m9p6254m47p6ptw32nkhmgmb
  text: 'toolmount lane: started on worktree lane/toolmount from main 0d0b2a5d'
  timestamp: 2026-12-12T22:30:31.316820+00:00
- actor: wballard
  id: 01m9p79amw9vn3s8r70xe0e1g4
  text: 'toolmount lane: API check of Multitool main 99c790b9 (our pin cdb26822 is its parent). EXISTS: Builder.register(noun:tool:) (any FoundationModels.Tool under tools.<noun>.<tool.name>, registry only, not direct), Builder.addTool/addTools (standalone), Builder.withMCP(servers:), withOperationTool(noun:tool:) for OperationDescribing. DOES NOT EXIST: a mount form that states ''exposure tool, not direct'' for a plain host tool, and any generated direct tool (see 3q2q8t8). So nothing on our side is blocked by a package for the part ''host tools are found with searchTools and called with runCode'': RoutedACPAgent.registerHostTools(_:) could take (noun:, tools:) and the session composition could call builder.register(noun:tool:) before buildRegistry(). NOT DONE, because it is not a small change: 14 test files give hostTools to ScriptedPromptFixture and the scripted model calls the host tool DIRECTLY (RuleGateTests, RuleGateShortFormTests, RuleGateUnresolvedToolTests, SessionForkHandlerTests, LiveThoughtOrderTests, SessionCancelStopsAllWorkTests, SessionHistory*Tests, AgentTranscriptWiringTests, ScriptedUsageUpdateTests, HeadlessCLITests); the rule-gate ones are security tests of the gate on a direct call, and the history lane edits SessionHistory*Tests now. The production composition does not call registerHostTools (only the tests do); the app (TestudoApp) gives tools through session tool factories, which already go through withOperationTool. Needs a decision of the lead: (1) rewrite those 14 suites to call through runCode, after the history lane landed, or (2) keep registerHostTools as a test-only direct seam and close the card with the doc saying so. The MCP part (withMCP(servers:) only) is already the case: MCPComposition roster -> MCPBackgroundConnect -> SurfaceRefresher.addServer. Card stays open.'
  timestamp: 2026-12-12T22:51:54.908457+00:00
- actor: wballard
  id: 01m9qgd5w6hkphxjr70714y3tm
  text: 'Landed 86e77b77 (main cf5c8d9d): registerHostTools is the documented test-only direct seam; its doc comment says so. README/ARCHITECTURE do not mention it. Complete.'
  timestamp: 2026-12-13T10:50:32.710306+00:00
position_column: done
position_ordinal: ffffffffffbf80
title: 'TS8: host tools and MCP servers are found, not direct (registerHostTools API)'
---
Part of ^xbwvetq. Needs step 2 (Multitool's mount for a plain host tool). User decision: MCP server tools and the app's tools are NOT direct tools; a model finds them with `searchTools` and calls them through `runCode` (`tools.<server>.<tool>`). They still go through the builder before `buildRegistry()`. Change `RoutedACPAgent.registerHostTools(_:)` to the Multitool form (noun, verb; exposure tool, not direct), and the MCP composition to `withMCP(servers:)` only. Tell testudoapp-a4 the API. #tool-surface
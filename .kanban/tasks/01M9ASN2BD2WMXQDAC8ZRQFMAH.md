---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv9qx52qym0b73d1hxmsh9
  text: 'TRIAGE 2026-12-10: BLOCKED ON Multitool''s mount for a plain host tool (`withHostTool(_:noun:verb:exposure:)`; not on Multitool origin/main, only `withMCP(servers:)` is, MultiToolBuilder+Capabilities.swift:322) and the coordinator''s release of step 5. `registerHostTools` on main is unchanged.'
  timestamp: 2026-12-10T11:26:58.981528+00:00
position_column: todo
position_ordinal: d180
title: 'TS8: host tools and MCP servers are found, not direct (registerHostTools API)'
---
Part of ^xbwvetq. Needs step 2 (Multitool's mount for a plain host tool). User decision: MCP server tools and the app's tools are NOT direct tools; a model finds them with `searchTools` and calls them through `runCode` (`tools.<server>.<tool>`). They still go through the builder before `buildRegistry()`. Change `RoutedACPAgent.registerHostTools(_:)` to the Multitool form (noun, verb; exposure tool, not direct), and the MCP composition to `withMCP(servers:)` only. Tell testudoapp-a4 the API. #tool-surface
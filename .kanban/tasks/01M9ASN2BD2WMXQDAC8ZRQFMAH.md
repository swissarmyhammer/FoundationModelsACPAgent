---
assignees:
- claude-code
position_column: todo
position_ordinal: d180
title: 'TS8: host tools and MCP servers are found, not direct (registerHostTools API)'
---
Part of ^xbwvetq. Needs step 2 (Multitool's mount for a plain host tool). User decision: MCP server tools and the app's tools are NOT direct tools; a model finds them with `searchTools` and calls them through `runCode` (`tools.<server>.<tool>`). They still go through the builder before `buildRegistry()`. Change `RoutedACPAgent.registerHostTools(_:)` to the Multitool form (noun, verb; exposure tool, not direct), and the MCP composition to `withMCP(servers:)` only. Tell testudoapp-a4 the API. #tool-surface
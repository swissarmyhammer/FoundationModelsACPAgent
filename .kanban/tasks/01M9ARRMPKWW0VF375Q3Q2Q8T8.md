---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9arsg0jekkkahmcnkw7a2zd
  text: 'Multitool answer ("Tools from outside the catalog"): ALL go through the builder before `buildRegistry()`. (1) Session tool factories (`SessionOperationMount`, kanban) are `OperationDescribing` → `withOperationTool`; kanban has no tool calls (user decision): group only. (2) PROPOSAL: a plain host tool (`registerHostTools`, no `OperationDescribing`) is a noun with ONE operation through a new `withHostTool(_:noun:verb:exposure:)`; the host must state the exposure (no default); not a group (no schema); its direct tool is the plain tool; snippet `tools.<noun>.<verb>`. Our `registerHostTools` API then needs a noun, a verb and an exposure. (3) PROPOSAL: each MCP server is one noun through `withMCP(servers:)`; each server tool is an operation with `.tool` exposure; one direct tool per server with `op` = the server''s tool names. OPEN FOR THE USER: are server tools direct too, or only in a snippet and the index.'
  timestamp: 2026-12-08T12:06:57.298377+00:00
- actor: claude-code
  id: 01m9as0326dw3nkz6s90ppc2z8
  text: 'USER DECISION (2026-12-08, via Multitool), replaces the proposal above: (1) the model''s list = the 3 doors (searchTools, runCode, graphql) + ONE direct tool for each catalog noun with tool-exposed operations (verb as `op`). (2) MCP server tools (configuration and client) and plain app tools (`registerHostTools`) are NOT direct tools: they are FOUND with `searchTools`, then called as `tools.<server>.<tool>` in a runCode snippet. They still go through the builder before `buildRegistry()`. A server that connects mid-session changes only the registry and the index; the tool list does not change. (3) Each direct noun tool''s description and `op` choices are generated from the declaration. Kanban stays a GraphQL group only. No code until the go.'
  timestamp: 2026-12-08T12:10:33.414365+00:00
position_column: todo
position_ordinal: c880
title: 'One tool mount: each tool through withOperationTool, three doors (after the unified GraphQL design)'
---
The user's rule of how a tool is offered (2026-12-08), Multitool design `/tmp/sah-shared/multitool-unified-graphql-half.md`, section "THE RULE of how a tool is offered". WAIT for the coordinator's go: no code before the design is final (hold on tool operations and renames).

For ACPAgent:
- ONE mount: each tool goes through `withOperationTool` before `buildRegistry()`. `ToolCatalog.makeStandaloneTools`, `endpointToolNames` as model tools, and the late `rules` append (SessionSetup.swift:1359) go away.
- Mount the list that Multitool's `makeSessionToolsAndStaging` returns: searchTools, runCode, graphql, and one direct tool for each noun with tool-exposed operations. We add no model tool of our own.
- `alwaysOnToolNames` becomes the 3 doors.
- `.applying(agent:)` filters nouns in the registry, so one filter removes a noun from the tool list, `tools.*` and the index.
- Groups only, with no direct tool: rules, models, marketplaces, mcpServers, settings, kanban, schedules, environment, external sessions.
- Check: the host tools (`registerHostTools`), the session tool factories (`SessionOperationMount`, kanban) and the client MCP servers also go through the one mount.

#step-3-followup
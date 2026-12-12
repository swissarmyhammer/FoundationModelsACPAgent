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
- actor: claude-code
  id: 01m9ct3khf4twme6s21b6xwkgg
  text: 'MEASURE (Kanban''s helper, card 6drbxrp, 2026-12-09, main c8d2cddd, m3u1): StdioContractTests'' one prompt is ONE model call of 15,375 tokens, of which 14,953 (96%) are TOOL DEFINITIONS (ToolCatalog.swift: rules :352, MCP servers :633, makeSessionsTool :656; see 0scg71p). On profile `large` (27B 8-bit) the prompt took 47–54 s alone and 126 s in a full run (GPU shared). A new process has no prompt cache, so the 15k tokens are read again at each start. This is the real cost: the three doors plus noun tools must cut the definitions. Decided: NO prompt cache on disk across processes (the user''s rule: no cache); NO test-only switch-off of tool sections (it hides the cost). Acceptance for this card: measure the tool-definition tokens of a default session before and after.'
  timestamp: 2026-12-09T07:08:26.031287+00:00
- actor: claude-code
  id: 01m9fvavfha7xkk7jn58cdvb1f
  text: 'TRIAGE 2026-12-10: BLOCKED ON the coordinator''s go for step 5 of the unified GraphQL move (the card says "No code until the go"; no go is recorded since the user decision of 2026-12-08). Not done: origin/main b1f2493c still mounts `makeStandaloneTools` (Tools/ToolCatalog.swift:615, :660) and `alwaysOnToolNames` = the endpoint tools + searchTools + graphql (:368-387); the `graphql` door is mounted already (^z8700f2).'
  timestamp: 2026-12-10T11:27:35.409342+00:00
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
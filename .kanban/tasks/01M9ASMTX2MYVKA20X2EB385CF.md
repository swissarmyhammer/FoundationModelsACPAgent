---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9az1f0c639k17wmfwcmkw2k
  text: 'Step-3 pilot finding (Marketplaces 8c23274, Extras b801a92; coordinator 2026-12-08): for a FOLDER (sessionFolder) endpoint, the HOST completes the group with its own session-to-endpoint map: `group.with(endpoint:)`. So at step 5 our lease (marketplaces lease, code context lease, kanban board source) must complete each folder group that way. Also: Extras e711ae8 has the one form of the version of `sah` (use it in place of our own join; see TS4 ^s7rg5cv).'
  timestamp: 2026-12-08T13:56:09.868864+00:00
- actor: claude-code
  id: 01m9b0dcbz3x26b0kxd7d08r73
  text: 'Multitool main 03bf53af (pins Extras 5d50858): the collection of GraphQL catalog groups: `Capability.graphQLGroups`, `Registry.graphQLGroups`, build refusals `.duplicateGroup` and `.illegalGroupVersion`. No break. This is the M2 base for TS5 (host groups + session groups) and the doctor rows (TS6 ^ae15rp3).'
  timestamp: 2026-12-08T14:20:08.959398+00:00
- actor: claude-code
  id: 01m9bbagf9t65xnnwcffmts5v3
  text: 'Multitool main 25cdfa60: `MCPServersTool` gives its `mcpServers` GraphQL group (`GraphQLCatalogGroupProviding`, `.catalog`, scope server, static SDL with no registry); our registry store still serves it. A host that mounts MCPServersTool sees the group in `Registry.graphQLGroups`. No break. For TS5: the `mcpServers` host group comes from this tool (no group code of ours).'
  timestamp: 2026-12-08T17:30:49.193726+00:00
- actor: claude-code
  id: 01m9bhczrsf190q9887ensygjk
  text: 'Agents main 018d30b (on Extras 376065e): BREAK a79ba27: `EmptyTrashInput` → `EmptyTrashAgentsInput` (agents endpoint) and `EmptyTrashSchedulesInput` (schedules endpoint): check our tests/documents that name it. Groups: AgentsTool gives `agents`, SchedulesTool gives `schedules` (GraphQLCatalogGroupProviding). NEW host API: `SchedulesTool.make(runner:machineName:sessionFolder:graph:)` — pass the ONE `SchedulesGraph` that the host makes as `graph:`, else no `schedules` group. Also: agents endpoint work verbs (startAgent, sendAgent, cancelAgent, agentRun, agentRuns; b4286be), the `otherMachine` state (7a497dc), version "3". Take at the next Agents pin (after lanes K/L).'
  timestamp: 2026-12-08T19:17:01.849751+00:00
position_column: todo
position_ordinal: ce80
title: 'TS5: the host composes the one schema: host groups and session groups'
---
Part of ^xbwvetq. Needs step 2. The agent gives its host groups (settings, profiles, snapshots, mcpServers: the endpoints of `agentGraphQLEndpoints`) and the session groups (kanban, code, rules, skills, agents, schedules, sessions, ...) through `Registry.graphQLGroups`, with the resolver `(session?) -> any GraphQLEndpoint`, so ONE schema exists with no live session. The `codeContext` endpoint that the host makes becomes the `code` group (owner CodeContext). The `snapshots` endpoint that the host makes (`SnapshotSessionKeys.makeEndpoint`) gives the `snapshots` group (owner Multitool). #tool-surface
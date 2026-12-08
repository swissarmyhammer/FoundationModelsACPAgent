---
assignees:
- claude-code
position_column: todo
position_ordinal: ce80
title: 'TS5: the host composes the one schema: host groups and session groups'
---
Part of ^xbwvetq. Needs step 2. The agent gives its host groups (settings, profiles, snapshots, mcpServers: the endpoints of `agentGraphQLEndpoints`) and the session groups (kanban, code, rules, skills, agents, schedules, sessions, ...) through `Registry.graphQLGroups`, with the resolver `(session?) -> any GraphQLEndpoint`, so ONE schema exists with no live session. The `codeContext` endpoint that the host makes becomes the `code` group (owner CodeContext). The `snapshots` endpoint that the host makes (`SnapshotSessionKeys.makeEndpoint`) gives the `snapshots` group (owner Multitool). #tool-surface
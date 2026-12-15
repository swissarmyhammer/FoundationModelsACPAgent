---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9aw61k6kc84471xpvwfjrk2
  text: ACCEPTED by the coordinator (2026-12-08) as proposed. Build the host part at step 5. The coordinator writes the rule into the skills draft branch `tool-surface`.
  timestamp: 2026-12-08T13:06:14.246738+00:00
- actor: claude-code
  id: 01m9fv9wpc36d2jn39cjewvazb
  text: 'TRIAGE 2026-12-10: BLOCKED ON the coordinator''s release of step 5 (the skill texts of the Skills `tool-surface` branch merge at step 5; accepted comment: "Build the host part at step 5"). ConfiguredTemplateGroups on main still has `tools.kanban.enabled` and no `graphql.<group>.enabled`.'
  timestamp: 2026-12-10T11:27:03.884917+00:00
- actor: wballard
  id: 01m9n3tfvxjxxmz09at9eywh1c
  text: 'Lane settings (2026-12-12): picked up in worktree FoundationModelsACPAgent-settings (branch lane/settings, from main 7fc77ca7).'
  timestamp: 2026-12-12T12:32:08.573960+00:00
- actor: wballard
  id: 01m9n5q35a2sz2vaxw5btqcdva
  text: 'LANDED on main: e8227d6f. skillsTemplateContext and runTemplateContext give tools.<noun>.enabled (files, shell, skills, agents, sessions, code, web, snapshots, mcp, ask) and graphql.<group>.enabled (agents, code, environment, files, git, kanban, marketplaces, mcpServers, profiles, rules, schedules, sessions, settings, skills, snapshots). tools.kanban/git/environment are gone; the code context key is code. The agent tools: keys change the noun flags only (the schema does not follow them, D90 c). Doors have no flag. Tests: TemplateFlagsTests; README documents both families. Note: the marketplaces and schedules groups are true in a real session; a test harness with no schedules graph still reports true. The skill texts in the Skills marketplace must use graphql.kanban.enabled in place of tools.kanban.enabled.'
  timestamp: 2026-12-12T13:05:14.410151+00:00
position_column: done
position_ordinal: ffffffffff9c80
title: 'TS10: skill template flags after the move (tools.<noun>.enabled, graphql.<group>.enabled)'
---
Part of ^xbwvetq. Needs step 2 (groups in the registry) and the release of step 5 (the skill texts on the `tool-surface` branch of skills merge at step 5). `ConfiguredTemplateGroups` (ToolCatalog.swift:1247) and `SessionToolSelection.templateGroups`: `tools.<noun>.enabled` = the noun tool is in the model's list (shell, agents, files, skills, sessions, web, code, snapshots); `tools.kanban.enabled` goes; NEW `graphql.<group>.enabled` = the group is in the one schema of the session (kanban, schedules, environment, git, profiles, settings, rules, ...). Same rule for both: the configuration is on, the mode allows it, and the agent filter keeps the noun. `tools.mcp.enabled` stays. No flag for the three doors. The run template context (`runTemplateContext`) gets the same. Proposal sent to the coordinator 2026-12-08. #tool-surface #skills
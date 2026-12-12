---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9e1cqdstskppzyf7gg7n26b
  text: 'Kanban main 48c13d41 (code f2218653): the Kanban GraphQL endpoint rewrites NO Kanban name now (the user''s "Refuse with a correction"); a wrong name fails validation, and the message lists the real names. Kanban''s pins unchanged (Extras 3fe3172, Multitool 139264c, FolderWatch 3256d473, Router 89fdc87d). AT our Kanban pin ≥ 48c13d41: our tests or texts that send a Kanban alias through `graphql` must use the real field names.'
  timestamp: 2026-12-09T18:34:59.385235+00:00
- actor: claude-code
  id: 01m9e36a2m9n16fzsqx7x5n6f0
  text: 'Rules main 363fccb is STRICT (on Extras cf85f4b; 614 tests): RulesGraph has no `nameRules`; the `rules` endpoint accepts only real names: removeRule, deleteRule, getRule, untrashRule, putBackRule, findRules, sentence and text fail with GRAPHQL_VALIDATION_FAILED and a correction. `RuleWork.mutation` counts only addRule, updateRule, trashRule, restoreRule and emptyTrash as rule edits. The `rules` TOOL keeps its forgiving op names. AT this pin: our RulesEndpointTests `aRemoveRuleMutationMovesTheFileOutOfTheRulesFolder` (sends `removeRule`) must send `trashRule`, or expect the correction; check our other rules tests for alias names. Strict owners still to come: CodeContext, Agents, Kanban, Marketplaces, Multitool.'
  timestamp: 2026-12-09T19:06:26.260610+00:00
- actor: claude-code
  id: 01m9e3b8esz6mebzpywk50pz55
  text: 'Agents main a6c2bc5 is STRICT (on Extras cf85f4b and Skills f6ba43a; full run 1630 tests): no document rewrite; a wrong name fails with GRAPHQL_VALIDATION_FAILED and `extensions.correction`. Our documents to the agents/schedules endpoints must use the real names: `startAgent` (not `runAgent`), `cancelAgent` (not `stopAgent`), `agent` (not `getAgent`), `after` (not `since`), `id` (not `name`) in `agent(id:)` and `schedule(id:)`, and `content`/`layer`/`path` in the agent inputs. Removed API: `AgentsGraph.rules`, `SchedulesGraph.rules`, `SchedulesGraph.nameRules`, `AgentsAliases.run`, `AgentsAliases.endpointNouns`, the endpoint-only alias tables. The tool''s `op` aliases stay. Strict still to come: CodeContext, Kanban, Marketplaces, Multitool.'
  timestamp: 2026-12-09T19:09:08.441528+00:00
- actor: claude-code
  id: 01m9e4easmbq177gy1qh98cr02
  text: 'CodeContext main 9ab0a4c is STRICT (on Extras cf85f4b; 1365 unit, 23 integration). Strict mains in: Rules 363fccb, Agents a6c2bc5, CodeContext 9ab0a4c, Skills f6ba43a. Still to come: Kanban, Marketplaces (branch strict-graphql e46b6e03), Multitool. The DiagnosticSeverity rename is CodeContext card ^acyeqwt (for mk1ja7g).'
  timestamp: 2026-12-09T19:28:17.716856+00:00
- actor: claude-code
  id: 01m9e5g5aw11jx3at0mty565hn
  text: 'Multitool main b7a0ba4a is STRICT (pins Extras 3ab2b23, CodeContext 9ab0a4c, Router cb502f9, FolderWatch 056040f; 5027 tests): a near-miss name is refused with `extensions.correction`; the composer rewrites nothing; no `extensions.rewrites`; no GraphQL aliases in its name tables (tool `op` forms stay); no public Swift symbol we use is removed. Strict mains now: Rules 363fccb, Agents a6c2bc5, CodeContext 9ab0a4c, Skills f6ba43a, Multitool b7a0ba4a. Still: Kanban, Marketplaces. NOTE: Multitool''s strict main also carries the watcher window pins (Router cb502f9, FolderWatch 056040f), so `strict/graphql` merges AFTER `watcher/one`.'
  timestamp: 2026-12-09T19:46:46.236816+00:00
- actor: claude-code
  id: 01m9e60aayher92bk12kc4b9sx
  text: 'Marketplaces main 16c1470 is STRICT (Extras cf85f4b; also has step 4 5de2109): no name rules; an old name (a field alias, an id alias, `removeMarketplace`, `limit`/`cursor` on a query) gets GRAPHQL_VALIDATION_FAILED with a correction; the tool keeps its aliases. Strict mains now: Rules 363fccb, Agents a6c2bc5, CodeContext 9ab0a4c, Skills f6ba43a, Multitool b7a0ba4a, Marketplaces 16c1470. ONLY Kanban is left.'
  timestamp: 2026-12-09T19:55:35.646245+00:00
- actor: claude-code
  id: 01m9fv7zntxq1ze7am94etdn46
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — 3229cf60 removes the name rules of the models and settings endpoints (watcher/one SettingsGraph.swift:176 and ModelsGraph.swift:201 pass `nameHints: [:]`, and there is no `rules:` argument). The strict branch is merged into watcher/one (636a271e), and 132d0e1a builds on the strict Kanban main. On origin/main the aliases are still there: SettingsGraph.swift:87-88 "set"/"clear", ModelsGraph.swift:185 `rules: Self.rules`.'
  timestamp: 2026-12-10T11:26:01.402940+00:00
- actor: wballard
  id: 01m9n22ne0czn469a638ky6wsz
  text: 'The endpoints rewrite no name now. A wrong name fails validation and the message names the right field. Done in 3229cf60 (tests: SettingsGraphTests.anOldNameGetsTheCorrection and the models ones). Closed by the board sweep of 2026-12-12 against main 7fc77ca7.'
  timestamp: 2026-12-12T12:01:39.264271+00:00
position_column: done
position_ordinal: ffffffffca80
title: 'Strict GraphQL: no alias rewrite; a wrong name is refused with a correction (a window)'
---
The user's decision "Refuse with a correction", built on Extras branch `strict-graphql` f602087 (merges only in the coordinator's window): NO document rewrite; `GraphQLNameRules`, `rules:`, `NounAliasTable.rootFields`, `.arguments` and `extensions.rewrites` are REMOVED. A document that uses an alias (e.g. `set` for `updateSetting`) is refused with a correction that names the right field. Our list (file: /tmp/sah-shared/extras-strict-graphql-breaks.md): Sources: Models/ModelsGraph.swift:71, :185, :202; Models/ModelsNouns.swift:17, :26; Settings/SettingsGraph.swift:78-79, :178, :198. Tests: ModelsConformanceTests:55; SettingsGraphTests:101-116, :584-586; SettingsGraphFixture:370, :388; ModelsGraphProfileCatalogTests:521, :628; and each test that sends `set`/`clear` for updateSetting/clearSetting on purpose (they now expect the correction). Prepare on a branch against `strict-graphql`; MERGE only in the window. Test: an alias name gets the correction with the right field, and the right name works. TestudoApp's documents must use the real field names (tell the app). #graphql #break
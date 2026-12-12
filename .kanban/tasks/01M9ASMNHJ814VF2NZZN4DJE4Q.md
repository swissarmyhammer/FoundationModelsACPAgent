---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9avhe6z6t57gxnw1yexqmq2
  text: 'Extras 7e81749 (SHARED-SURFACES part 4, accepted): a noun keyed by a key path. Settings group: `id: ID!` = key path joined with `.` (a part holding `.` or `\` gets a `\` before it); item gives `keyPath: [String!]!`; `show(id)`; `list(filter, first, after)` page with OPTIONAL `cwd`; standard `search`; `remove` = clear the value in its layer (today `clearSetting`); `diagnostics` = today `problems(cwd)`. `sections` stays non-standard (asked Extras whether it becomes a `section:` filter key).'
  timestamp: 2026-12-08T12:54:59.039189+00:00
- actor: claude-code
  id: 01m9avhj1hcpcma0s53cpas8py
  text: 'Extras answer: do BOTH. Keep `sections` as a non-standard field (a filter cannot give the list of section names), AND give `list` the filter key `section:<name>` so the items of one section come in the standard page.'
  timestamp: 2026-12-08T12:55:02.961423+00:00
- actor: claude-code
  id: 01m9az8gz94dbr9w0xr0x671ka
  text: 'RELEASED after lane H merges (additive part only): give the `settings` group (Extras b801a92 `GraphQLCatalogGroup`, pilot Marketplaces 8c23274). Send Extras and the coordinator what of `settings` does not fit the standard form.'
  timestamp: 2026-12-08T14:00:01.257613+00:00
- actor: claude-code
  id: 01m9b00tr212x8r80ej5zv6k9m
  text: 'ACCEPTED (coordinator, L1): `problems` becomes the standard paged `diagnostics` of the settings group. `sections` stays an array as a stated exception, reason "the size comes from code, not from stored data".'
  timestamp: 2026-12-08T14:13:17.698142+00:00
- actor: claude-code
  id: 01m9fv9eqbcgg7wrjm9ne5rmpm
  text: 'TRIAGE 2026-12-10: READY — the additive part was released "after lane H merges" and lane H is on origin/main (b1f2493c); no `settings` group exists on main or watcher/one (CatalogMounts.swift on main gives only rules/agents/schedules groups; `GraphQLCatalogGroup.owner` and the catalog form are on Extras main). Build `SettingsGraph` as the `settings` group (owner "FoundationModelsACPAgent", `diagnostics` paged, `sections` stated exception, `section:` filter key).'
  timestamp: 2026-12-10T11:26:49.579554+00:00
- actor: claude-code
  id: 01m9g5xprg5q380zjrg9a5a36h
  text: 'Lane E proposed names (sent to the coordinator; waits on its decision). settings: show, diagnostics (was problems; hint), sections, reasoningEffort, cursor, update, clear, setReasoningEffort, feed settingsChanged. profiles (card hz0xypm; the endpoint is models today): list, show, profileNotes, diagnostics, models, cursor, add, update, save, remove, feed profilesChanged. Lead''s lean: the group is `profiles`, and problems → diagnostics.'
  timestamp: 2026-12-10T14:32:38.928571+00:00
- actor: claude-code
  id: 01m9g5ydebz08f503hmhzf0e7s
  text: 'DECIDED (coordinator): group `profiles` (models stays a field), `diagnostics` (the hint problems→diagnostics stays only if a test shows that the nearest-name correction misses it). Schema-only form accepted; brief /tmp/sah-shared/schema-only-group.md; the coordinator sends Extras (SchemaOnlyGraphQLEndpoint) and each owner its maker line, and sends TestudoApp the names. Lane E builds the settings and profiles groups now; the composition comes when Extras gives its id.'
  timestamp: 2026-12-10T14:33:02.155036+00:00
- actor: claude-code
  id: 01m9g626fcse32ed48szrnay36
  text: 'Skills'' maker: `SkillsGraph.schemaOnlyGroup(mode: ToolMode)` (required mode; only .open has runScript). Pass RoutedACPAgent.toolMode (one per agent, so the start schema equals each session''s). Id after Extras'' SchemaOnlyGraphQLEndpoint.'
  timestamp: 2026-12-10T14:35:06.092290+00:00
- actor: claude-code
  id: 01m9g6an06we6kqdc5zyb4qjbg
  text: 'Extras main 379c99a: SchemaOnlyGraphQLEndpoint(name:version:scope:schema:fieldMarks:nameHints:) (all required; execute/subscribe → STORE_NOT_BOUND; bind with GraphQLCatalogGroup.with(endpoint:)); check with GraphQLSchemaOnlyGroupCheck.problems(schemaOnly:live:). Sent to lane E, which also takes the working-directory sites (kkq0vwz) because 379c99a is after 7589cd8.'
  timestamp: 2026-12-10T14:39:43.110564+00:00
- actor: claude-code
  id: 01m9g76bay76nw4txzwk9hjvfm
  text: 'Marketplaces main 0af04de: MarketplacesGraph.schemaOnlyGroup() (scope sessionFolder; no store; STORE_NOT_BOUND; check clean). step5-tool is now 5a6e4a5 (was 9a5fe515). Sent to lane E.'
  timestamp: 2026-12-10T14:54:50.718760+00:00
- actor: claude-code
  id: 01m9g7d1z5484wp63qgmzrc5tm
  text: 'CodeContext main 93203fa: CodeContextGraph.schemaOnlyGroup() (group `code`; no CodeContext, index, LSP or watcher; Extras 379c99a; 1402 unit / 25 integration; review clean). Its step-5 branches are rebased onto it next, and the owner sends the heads. Lane E takes the step-5 head when it comes.'
  timestamp: 2026-12-10T14:58:30.501871+00:00
- actor: wballard
  id: 01m9n27srwfj96edegrx3ghjp9
  text: The settings group is in the one sah endpoint. Commits 96ab9058 and 2682afda; tests AgentGroupsTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:27.548271+00:00
position_column: done
position_ordinal: fffffffffb80
title: 'TS3: give the `settings` group (GraphQL only)'
---
Part of ^xbwvetq. Needs step 1 and the release of step 3. `SettingsGraph` gives the group `settings` (noun setting; scope server). The `query settings` operation of `SettingsTool` states `exposure: .graphQL` until step 5 removes the tool. Marks from the field view. The catalog test moves to the group check. #tool-surface
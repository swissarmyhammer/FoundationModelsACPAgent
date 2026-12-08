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
position_column: todo
position_ordinal: cc80
title: 'TS3: give the `settings` group (GraphQL only)'
---
Part of ^xbwvetq. Needs step 1 and the release of step 3. `SettingsGraph` gives the group `settings` (noun setting; scope server). The `query settings` operation of `SettingsTool` states `exposure: .graphQL` until step 5 removes the tool. Marks from the field view. The catalog test moves to the group check. #tool-surface
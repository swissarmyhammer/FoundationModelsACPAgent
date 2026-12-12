---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m99yshzqb8x98rd9xd5qa7s0
  text: 'Marketplaces main eadd8ec (2026-12-07, BREAKING, needs Extras c178ffa or later; take with lane H''s pin move): the Trash of a marketplace. (1) `MarketplaceRegistry.remove(id:)` is GONE (no public delete outside `empty trash`; we have no caller). (2) Our `SettingsMarketplaceSourceStorage` must adopt Extras `TrashStorage<MarketplaceSource>` (`loadTrash()`, `save(live:trash:)` in one write), else `trash marketplace` gives MARKETPLACES_UNAVAILABLE ("This host has no Trash."). (3) Endpoint: `removeMarketplace` is an alias of `trashMarketplace(input: {id, layer})`, plus `restoreMarketplace`, `emptyTrash(input: EmptyTrashInput!)`, item fields `trashID`, `trashedAt`, `uncovered`. (4) `MarketplacesGraph` inits take `now:` (default the clock). `empty trash` deletes the cache folder of each emptied marketplace that no live list has. Our tests that remove a marketplace through the endpoint/tool must expect the Trash.'
  timestamp: 2026-12-08T04:32:36.343096+00:00
- actor: claude-code
  id: 01m9ayxrr2fgf81gyre6rq9m9p
  text: 'Lane H (2026-12-08), coordinator decision D2 (yes, no migration): written, not built yet. `SettingsMarketplaceSourceStorage` adopts `TrashStorage<MarketplaceSource>`: `loadTrash()` reads `tools.marketplacesTrash` of its level; `save(live:trash:)` writes the live list and the Trash list in ONE write through a new `SettingsStore.set(_ values:level:byChildRun:)`, and refuses a child run. New roster key `ToolsConfiguration.marketplacesTrash: [TrashedItem<MarketplaceSource>]` (builtin file `marketplacesTrash: []`, README rows, schema check skips the list body); `MarketplacesSettingKey.trashKeyPath`. The record''s YAML: trashID, item, index, trashed (ISO 8601 text). Tests: MarketplaceSettingsTrashTests (trash, record, restore, empty trash, reload). NOT done: the MCP server half (`SettingsMCPServerStorage`) — D2 named only the marketplaces.'
  timestamp: 2026-12-08T13:54:08.770880+00:00
- actor: claude-code
  id: 01m9fvahhvakyy8ke803g7et1q
  text: 'TRIAGE 2026-12-10: DONE — on origin/main: ca06962a (^xpkx32w: `SettingsMarketplaceSourceStorage` is a `TrashStorage<MarketplaceSource>`, `tools.marketplacesTrash`, one write) and 0b743c49 (^qjhygat: `SettingsMCPServerStorage: MCPServerStorage, TrashStorage`, Settings/SettingsMCPServerStorage.swift:41).'
  timestamp: 2026-12-10T11:27:25.243289+00:00
depends_on:
- 01M998QVCJHXYHP4BM0Q293D42
position_column: done
position_ordinal: ffffffffba80
title: 'The settings Trash for marketplaces and MCP servers: a trashed list beside the live list'
---
From the coordinator (2026-12-07). After the rule gate lane (bvb4ck3).

Extras `main` 4a10b6c, `docs/SHARED-SURFACES.md`: the SETTINGS form of the Trash. `TrashedItem<Item>` and `TrashStorage<Item>`: a trashed list beside the live list in the host's storage (`tools.marketplaces`, `tools.mcp` in our `config.yaml`). A host with no Trash refuses a `trash`. `empty trash` takes `ids` and empties its own noun only. `restore` takes `id` and `trashID`.

## Work
- `SettingsMarketplaceSourceStorage` and `SettingsMCPServerStorage` get a trashed list (read the file for the exact protocol first).
- If our storage cannot hold it as written, tell Marketplaces and Multitool (through the coordinator) before code.
- Ask before a change of the stored format (the product is not shipped, but a migration needs a yes).
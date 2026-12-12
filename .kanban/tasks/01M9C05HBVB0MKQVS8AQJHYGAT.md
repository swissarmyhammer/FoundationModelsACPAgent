---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9c06582pz2y50049yjfkkdp
  text: 'The coordinator CONFIRMS the Keychain design (2026-12-08): a secret of a trashed server must NOT stay readable under its live name. Test that explicitly.'
  timestamp: 2026-12-08T23:35:26.722734+00:00
position_column: done
position_ordinal: ffffffffa080
title: 'MCP server Trash: SettingsMCPServerStorage adopts TrashStorage, with the Keychain secrets moved by trash id'
---
The MCP server half of ^xpkx32w. Multitool main 139264c3 (the Trash of an MCP server). BREAKS at that Multitool pin:
1. `MCPServerRegistry.remove(named:)` is gone (used at Tests/.../MCPServerSecretCleanupTests.swift:47 and :125): use `trash(named:at:)`, then `emptyTrash(ids:)` for a real delete.
2. `SettingsMCPServerStorage` (Settings/SettingsMCPServerStorage.swift:30) must adopt Extras' `TrashStorage` (as `SettingsMarketplaceSourceStorage` did: a stored list `tools.mcpTrash` (name it as the marketplace one, `tools.marketplacesTrash`) beside the live list, one write with `TrashStorage.save(live:trash:)`, a child run cannot change it). Until then, trash/restore/empty give `MCP_SERVERS_UNAVAILABLE` ("This host has no Trash."), so a model cannot take a server away at all.
3. `MCPServerRegistryError.tagsInBothLists` is gone; a tag edit throws Extras' `TagEditError` (INVALID_TAGS).
New API: `trash(named:at:)`, `restore(named:trashID:)`, `emptyTrash(ids:)`, `trashed()`, `init(…, now:)`; errors `.noTrash`, `.notInTrash`, `.liveNameTaken`. The op `remove mcp server` is now `trash mcp server` (remove, delete, rm, del are synonyms); `show mcp server` takes a required `id` (no id → the list).
KEYCHAIN (Multitool's recommendation): our storage deletes each Keychain item that no live server uses, keyed by NAME (`mcp.<server>.…`); a trashed record and a new live server of the same name would share them, and a trash would lose the secrets. So: (a) at a trash, move the record's secrets to keys of its trash id (for example `mcp.trash.<trashID>.header.<name>`) and rewrite the record's `keychain:` references; (b) at a restore, move them back (a restore is refused while a live server has the name, so nothing is overwritten); (c) at an empty, delete the items of the records that went (compare the old and new Trash lists in `save(live:trash:)`).
Tests: trash keeps the secret (moved), restore gives it back, empty deletes it, a new live server of the same name does not see the trashed secret; a list survives a reload. #settings #security
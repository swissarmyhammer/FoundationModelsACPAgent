---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fvakhqnsjenr0cdcx839p9
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — the facts file of the marketplaces and its watch came in a dotfolder-stack form: a23a4925 and 8887910c (^p6r30tk: each session''s endpoint watches the user''s facts file; the store finds it in its user stack, `factsStack(of:)` in Configuration/SettingsProfileMarketplaces.swift:298) and f537f269 (^qytf60q). origin/main b1f2493c has no facts wiring for the marketplaces.'
  timestamp: 2026-12-10T11:27:27.287452+00:00
- actor: wballard
  id: 01m9n27wy5ska4x110esbvhgb1
  text: The marketplaces store takes its facts file from the user's dotfolder stack and the graph watches it through the host folder watcher. Commits a23a4925, 8887910c and f537f269. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:30.789552+00:00
position_column: done
position_ordinal: fffffffffd80
title: 'Marketplace tags: give the store the facts file and the graph the host folder watcher'
---
From Marketplaces (2026-12-07): the tags of a marketplace are on its `main` a1150fc (with 0049fc4, the removal of a cache folder). It needs Extras 4b2f916 or later, so take it with lane H's pin move or after it.

## Work
1. `LiveMarketplaceStore(..., environment:, factsFile:)`: give `<root of our highest user layer>/marketplaces.facts.yaml` (`CatalogItemFacts.fileURL(layerRoot:nouns: "marketplaces")`). The store reads the `enabled` of a read-only marketplace from it.
2. `MarketplacesGraph(store:folderWatcher:)` (Live and Folder stores): the graph takes the facts file from the store; give it `HostFolderWatcher.shared`, for hand edits of the facts file.
3. `MarketplacesGraph(registry:..., factsFile:, folderWatcher:)` and `(defaultSources:..., factsFile:, folderWatcher:)`: give both directly.
- With no facts file, a tag or `enable`/`disable` of a READ-ONLY marketplace gives `MARKETPLACES_UNAVAILABLE`; a writable list works with none.
- New in Marketplaces: `MarketplaceStore.removeCacheFolder(of:userList:cacheDirectory:)` and `unusedCacheFolders(userList:cacheDirectory:)` (a doctor row or a cleanup can use them; ask before deleting user data).
- New dependency of Marketplaces: FolderWatch (`main`).

## Test
A tag and `disable` of a read-only default marketplace work with the facts file, and the facts file's hand edit is read (FolderWatch test support, no sleeps).
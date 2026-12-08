---
assignees:
- claude-code
position_column: todo
position_ordinal: c380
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
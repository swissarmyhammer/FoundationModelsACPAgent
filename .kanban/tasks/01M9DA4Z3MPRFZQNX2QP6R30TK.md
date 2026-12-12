---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9eenj64eee5hmqqgeqz8see
  text: 'Marketplaces branch `facts-from-stack` 9d4cee1 (NOT on main; a named break, waits for the coordinator''s window): the facts file is no longer a parameter: it lives in the root of the HIGHEST USER layer of the given dotfolder stack (`<root>/marketplaces.facts.yaml`). Our lines: (1) SettingsProfileMarketplaces.swift:~279 `LiveMarketplaceStore(...)` adds `stack:` (required; `makeLiveStore(over:cacheDirectory:environment:transport:)` takes the stack); (2) MarketplaceStoreTable.swift:~298 `MarketplacesGraph(store:, watchService:)` (no `stack:` of its own; the store gives it); (3) any `MarketplaceStore(sources:…)` takes `stack:` (none in Sources; check tests); (4) tests: `FactsStacks.none` / `FactsStacks.user(root)` (MarketplaceFixtures). The joined branch''s a23a4925 passes a facts FILE today: rework it at this pin.'
  timestamp: 2026-12-09T22:27:00.420524+00:00
- actor: claude-code
  id: 01m9fv7nyzkhc4114h7j7mv0mv
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — a23a4925 (each session''s endpoint watches the user facts file) and 8887910c (the store finds the facts file in its user stack, the facts-from-stack rework the last comment asked for) are on origin/watcher/one only; none is on origin/main.'
  timestamp: 2026-12-10T11:25:51.455943+00:00
- actor: wballard
  id: 01m9n27r57qmd0z6p47vz90hnm
  text: Each session's marketplaces endpoint watches the user facts file through the dotfolder stack. Commits a23a4925 and 8887910c; test aWriteOfTheFactsFileByAnotherStoreReachesARunningSession. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:25.895987+00:00
position_column: done
position_ordinal: fffffffffa80
title: 'The marketplaces facts watch is off in our host: another process''s change does not reach a running session'
---
Found for the coordinator (2026-12-09). We pass no facts file to the live store (Configuration/SettingsProfileMarketplaces.swift:279, `LiveMarketplaceStore(...)` with no `factsFile:`), and the session endpoint `MarketplacesGraph(store:)` (Tools/MarketplaceStoreTable.swift:298) gets no `folderWatcher:` (default nil), so the facts file is never watched. A change of the marketplace facts by another process (a second window, a sync on another Mac) does not reach a running session's endpoint or feed.
FIX at the dotfolder watch window (Extras' dotfolder watch on FolderWatch; the user's rule: watches through the dotfolder system): the facts file lives in the user layer root (as Skills' `SkillFactsFile.facts(in: plan.layers)`); Marketplaces gets the user layer's stack and the host's ONE `DotfolderWatchService` (its option b); our host passes both to the live store and to each session's `MarketplacesGraph`. Test: a write of the facts file by another process (a second store over the same home) reaches a running session's `marketplaces` change feed. #bug
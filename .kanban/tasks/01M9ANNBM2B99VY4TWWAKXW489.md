---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9annwxdm10qbmm365fhbxv2
  text: 'testudoapp-a4 (card ^xnv8zdn there) waits for two events. Tell it: (1) when step 3 with 3595943d is on ACPAgent main (its manifests cannot name a branch); (2) when `.skipped` moves into `ProfileMarketplaceProgress`. Its stopgap launch window of lane G stays held until then.'
  timestamp: 2026-12-08T11:12:33.709719+00:00
- actor: claude-code
  id: 01m9aq2rq5bwb4h27241eep3p2
  text: 'Marketplaces main 4922fc9 (tip b4a2b33) has `ProfileMarketplaceProgress.skipped(ids:)`. When the caller of `updateAutomatically(reporting:)` cancels its wait, the last step is `.skipped(ids:)`, then the call throws `CancellationError`. `ids` = the git marketplaces whose pass did not end, in list order (empty when the list was not read before the cancel); their passes continue and their snapshots stay. A task cancelled before the call gets no step. At the pin move: add the case to each exhaustive switch (`AgentComposition.marketplaceProgressLine`, `MarketplacesDoctor`), then drop `MarketplaceLaunchStep.skipped(ids:)` and the `pending` list of `MarketplaceLaunchSync`. Then tell testudoapp-a4. Note: Marketplaces eadd8ec (Trash, BREAKING) is before this tip, so this pin move also takes card xpkx32w.'
  timestamp: 2026-12-08T11:37:03.973284+00:00
- actor: claude-code
  id: 01m9fvanj43cq3j302a6stfpw7
  text: 'TRIAGE 2026-12-10: READY — the `skipped` half is DONE (ca06962a: `ProfileMarketplaceProgress.skipped(ids:)`, our `MarketplaceLaunchStep.skipped` gone). The main part is not done: the launch sync still makes its own stores over in-memory lists (`makeLaunchStore`, Configuration/SettingsProfileMarketplaces.swift:177-192 on origin/main and on watcher/one), separate from the settings stores of `MarketplaceStoreTable`. Medium; nothing outside this repository blocks it. Tell testudoapp-a4 when it is pushed.'
  timestamp: 2026-12-10T11:27:29.348101+00:00
- actor: wballard
  id: 01m9n3tvtzq8tfymsxp8ewhr12
  text: 'Lane settings (2026-12-12): picked up in worktree FoundationModelsACPAgent-settings (branch lane/settings, from main 7fc77ca7).'
  timestamp: 2026-12-12T12:32:20.831007+00:00
- actor: wballard
  id: 01m9n61x4aeycv64r6zha00d82
  text: 'NOT DONE by lane settings (2026-12-12), left open for a lane that can hold the startup path for a day. Read of the code (main 0b084eeb): the launch sync runs BEFORE the agent exists, because the profile choice (firstModelChoice -> fallbackName) feeds SettingsStore.fallbackProfileName (a let) and the Router. So one store needs: (1) SettingsStore.fallbackProfileName settable one time (private(set) var behind a lock) ; (2) ComposedAgent.compose and AgentComposition make the SettingsStore, the MarketplaceRegistry over SettingsMarketplaceSourceStorage, the user LiveMarketplaceStore and the MarketplaceStoreTable BEFORE the profile choice, and pass the table into RoutedACPAgent.init in place of the ones it builds at ~line 947; (3) syncAtLaunch takes the FolderMarketplaceStore of the table lease of the cwd in place of makeLaunchStore (delete makeLaunchStore and the InMemoryMarketplaceSourceStorage copies); (4) the secret store default (KeychainSecretStore.loginKeychain) must be made once and shared. Tests to change: MarketplaceLaunchSync tests that gate a transport, MarketplaceStoreTableTests. The skipped(ids:) half is done (ca06962a). Tell testudoapp-a4 when pushed.'
  timestamp: 2026-12-12T13:11:08.682022+00:00
- actor: wballard
  id: 01m9ntcc0t9apebtcj6fvpckwf
  text: 'Landed on main 95700be2. LaunchStores (settings store, registry, table) is made before the first model choice (ComposedAgent.compose and RoutedACPAgent.init); the launch sync runs over MarketplaceStoreTable.launchStore(of:) (USER store for no folder, the leased folder store else, one lease held until the table stops); SettingsStore.chooseFallbackProfileName(_:) sets the fallback one time; MarketplaceLaunchSync no longer owns or stops a store. The skipped step item was already done (ProfileMarketplaceProgress.skipped exists, MarketplaceLaunchStep has no skipped). Tests: theLaunchStoreOfAFolderIsTheStoreOfItsSessions, theLaunchHoldsTheStoreOfItsFolderUntilTheTableStops, theLaunchStoreOfNoFolderIsTheStoreOfTheUserList, aFallbackProfileChosenAfterTheStoreIsMadeReachesItsLoaders. Filtered run: MarketplaceLaunchSyncTests, SettingsProfileMarketplacesTests, MarketplaceStoreTableTests, SettingsStoreTests, ComposedAgentTests: 87 tests green. Note: the launch of a project folder now uses the fetch time limit of the user level store (a project level limit is not applied to a folder store anywhere).'
  timestamp: 2026-12-12T19:06:23.130574+00:00
position_column: done
position_ordinal: ffffffffffae80
title: One marketplace store for the launch sync and the settings
---
Decision of the coordinator (2026-12-08), lane D (3595943d), question 1: use ONE store.

Now `MarketplaceLaunchSync` and the settings each have a marketplace store. Make one store:
- The fallback name of the settings store can be set one time.
- `compose` makes the stores before the profile choice (`firstModelChoice(cwd:using:launch:)`).
- The launch sync and the settings use the same store.

Do this after step 3 (with lane D) is pushed.

Also: when Marketplaces adds the `skipped` case to `ProfileMarketplaceProgress` (decision question 3), remove our step `MarketplaceLaunchStep.skipped(ids:)` and use that case. Tell testudoapp-a4.

#step-3-followup
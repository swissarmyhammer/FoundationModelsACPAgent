---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8qet9h2hch37abjyevs111v
  text: |-
    Research:
    - Extras 8d8eb1d `start()` = applyPendingSnapshots, rewriteOldFormatSnapshots (no network, from repo.git), runPassOverEverySource (update pass), startIntervalLoop. `stop()` ends the loop.
    - Extras already locks: each sync and each rewrite holds `MarketplaceCache.withWriterLock` (flock, LOCK_NB) on the marketplace folder. One writer per folder at a time, also across processes. A second writer gets `writerLockHeld`, the pass fails, the last good snapshot stays. Each session store already shares the cache folder with the other session stores through this lock.
    - In this process, the first model choice (`ComposedAgent.compose`, `RoutedACPAgent.init`) runs before any session store exists. Thus no new shared store is necessary; the Extras lock covers the other processes.
    - `SnapshotWriter.formatFileName` (".snapshot-format") is internal in Extras; the test names the file itself.
    - Pin moved: Package.resolved foundationmodelsextras = 8d8eb1dcff06afe640030640844a7ba5fae3b887.
  timestamp: 2026-12-01T00:07:03.458024+00:00
- actor: claude-code
  id: 01m8qf33m3xae47cs8qaq9aw3h
  text: |-
    Implementation landed.
    - `ProfileMarketplaces.cloneMissing(cwd:reporting:)` is now `startAtLaunch(cwd:reporting:)` (no other caller in the sibling repositories). It makes one store, clones each missing marketplace with `update(id)` (the `marketplaceProgress` steps stay the same), then calls `start()` (old-format rewrite with no network, then the update pass) and `stop()`. `firstModelChoice` calls it.
    - Concurrency: no new lock. Each Extras write holds the flock writer lock of the marketplace folder, also across processes. In this process the first model choice runs before the first session store. The doc comment of `startAtLaunch` tells this.
    - Test `anOldFormatSnapshotGivesItsProfilesAfterTheLaunchWithNoNetwork`: clone, delete `.snapshot-format` and `profiles/` from the real snapshot folder (the Extras helper `makeFirstFormat` is private to the Extras tests, so the test does the same deletes), delete the remote repository, run `firstModelChoice`, expect `profiles/small.yaml`. RED before the change (file missing), GREEN after.
    - Full unit run: 3043 tests in 324 suites passed, 1 known issue (the existing `withKnownIssue` in HarnessSmokeTests), 0 warnings in the test log. The build prints the existing "missing creator for mutated node" note for the mlx-swift_Cmlx bundle; it is not from this change.
  timestamp: 2026-12-01T00:11:52.323909+00:00
- actor: claude-code
  id: 01m8qf35rjtrvc6s0xmqceky68
  text: |-
    ### implement — changed
    - evidence: 3 files — Sources/FoundationModelsACPAgent/Configuration/ProfileMarketplaces.swift, Sources/FoundationModelsACPAgent/RoutedACPAgent.swift, Tests/FoundationModelsACPAgentTests/ProfileMarketplacesTests.swift; Package.resolved (gitignored) Extras -> 8d8eb1d; `swift build --build-tests` Build complete!; `swift test --skip-build` 3043 tests passed, 1 known issue
    - next: /review
  timestamp: 2026-12-01T00:11:54.514009+00:00
- actor: claude-code
  id: 01m8qf6zez285wx2p9kyh0j7ta
  text: |-
    ### test — green
    - evidence: swift build --build-tests — "Build complete!", 0 warnings (only the dependency note "missing creator for mutated node ... mlx-swift_Cmlx.bundle"); swift test --skip-build — 3043 tests in 324 suites passed, 0 failed, 0 skipped. The 1 known issue is the on-purpose withKnownIssue in HarnessSmokeTests.orderedSubsequenceAssertionChecksOrderWithGaps, which proves the helper fails on a wrong order.
    - next: review
  timestamp: 2026-12-01T00:13:59.135871+00:00
- actor: claude-code
  id: 01m8qf98w374fb3mxhpgmn1dkm
  text: |-
    ### review — clean
    - evidence: review sha HEAD~1..HEAD (1546b13): 0 findings, 0 confirmed, 0 refuted; 7 attempted, 0 failed; 3 files reviewed, 2 .kanban files not reviewed (.reviewignore).
    - next: task moved to done. Push, then send the commit hash to the TestudoApp coordinator.
  timestamp: 2026-12-01T00:15:14.307478+00:00
position_column: done
position_ordinal: ffffffce80
title: Profile marketplaces call MarketplaceStore.start() at launch; Extras pin 8d8eb1d (D226 follow-up)
---
Request from the TestudoApp coordinator (session testudoapp-4f). The Testudo real-profile check fails: "No row of Model > Profile has the checkmark".

## Evidence
The app cache (`~/Library/Group Containers/group.testudo/Agent/skills-marketplace/skills-d4fdad4e`) has `current` -> a snapshot from 24 Nov, with no `profiles/`. Its `repo.git` does not hold skills commit f342e0e.

FoundationModelsExtras 8d8eb1d: at `MarketplaceStore.start()`, the store writes each old-format snapshot again (format 2, with `profiles/` and `MARKETPLACE.md`) from `repo.git`, with no network. Then it runs its update pass (it fetches when the remote head differs).

The gap in this repo: `ProfileMarketplaces.makeStore` never calls `start()`, and `cloneMissing` skips a marketplace that has a snapshot. Thus the profile layer of an existing install never writes the old snapshot again and never moves to a newer commit. Only `SessionMarketplaces.replace` calls `start()`.

## Do
- [x] The profile marketplaces call `start()` (or the same rewrite and update pass) at launch, before the first profile read. With no network, the rewrite still gives the profiles from `repo.git`. The first model choice keeps its `marketplaceProgress`.
- [x] If the session store and the profile store share one cache, make sure that they do not both write it at the same time.
- [x] Test: an install with an old-format snapshot (no `profiles/`) lists the profiles after the launch, with no network.
- [x] Move the Extras pin to 8d8eb1d (Package.resolved is gitignored; `swift package update FoundationModelsExtras`).

## After the push
Send the commit hash to the TestudoApp coordinator.
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8xxshs9yvvbpmbwrefgccvh
  text: |-
    ### implement — changed
    - Why the existing clone did not move: in the App Sandbox, libgit2 reads the global git config from the passwd home, and the sandbox cannot read `~/.gitconfig`. Each remote read thus failed with -3 in a few ms. `store.start()` gives no result, so the failure was silent. The profile read did not run too early: `start()` waits for its pass.
    - Fix 1, new C target `CGitConfigIsolation`: `fmacp_git_isolate_config()` starts libgit2 and sets the config search path of SYSTEM, XDG, GLOBAL and PROGRAMDATA to "". `ProfileMarketplaces.makeStore` calls it one time (`gitConfigIsolation`), before the first store of the process. The skill stores of the sessions use the same factory. Package.swift adds swift-libgit2 at exactly 1.9.7, the pin of Extras.
    - Fix 2, `startAtLaunch`: it reports `.cloning(ids:)`, then runs `store.update()` and gives each event to `progress` as `.finished(event)`, then runs `store.start()` (the rewrite of old snapshots with no network), then `stop()`. It returns only after the sync. A `.failed` event logs a warning with the error text and the kept version, and the launch uses the clone that it has.
    - Tests (local bare repository, no network):
      - `aStaleCloneMovesToTheRemoteHeadAtLaunch`
      - `aLaunchWithNoRemoteKeepsTheCloneAndReportsTheFailure`
      - `theStoreReadsNoGitConfigFile`
    - Evidence: `swift test --filter ProfileMarketplaces`: 16 passed. Full `swift test`: 3085 tests in 329 suites passed (1 expected known issue).
    - Testudo side: show the `.finished(.failed)` events of the progress when no profile loads.
  timestamp: 2026-12-03T12:24:14.377361+00:00
position_column: done
position_ordinal: ffffffd480
title: 'Launch: sync the marketplaces to the remote head before the router starts (sandbox libgit2 config fails the sync)'
---
## Problem
The built Testudo (ACPAgent 06383b7) fails each launch with NoProfileError "small". The clone `skills-d4fdad4e` stays at 6c1e13b (24 Nov, no `profiles` folder). The remote main f5f21ae has `profiles/`.

## Cause (Testudo probe)
- In the App Sandbox, libgit2 gets the global config folder from the passwd home, not from `$HOME`. It finds `~/.gitconfig` (on this Mac, a symlink into iCloud Drive). The sandbox cannot read it, so `git_config_open_default` returns -3 (GIT_ENOTFOUND) and gives no message. `git_remote_create_detached` thus fails, and the update pass fails at `remote_head` in a few ms.
- `ProfileMarketplaces.startAtLaunch` ignores the result of the update pass of `store.start()`. No log and no progress step tells of the failure.

## Decision of the user
"we need to have an up to date version of our marketplaces, including the default skill marketplace, before we start up a router". The fix is in ACPAgent.

## Plan
1. Add a C shim target that calls `git_libgit2_opts(GIT_OPT_SET_SEARCH_PATH, level, "")` for SYSTEM, XDG, GLOBAL and PROGRAMDATA. The store factory calls it one time before it makes a store. Then libgit2 reads no user or system git config.
2. `startAtLaunch`: after `store.start()`, run `store.update()`, give each event to `progress` as `.finished(event)`, and log each failure with its error text. When the store is offline, the launch uses the clone that it has and logs that the clone is not current.
3. Tests with a local bare repository:
   - A stale clone with no `profiles` folder moves to the head at launch and gives its profiles.
   - An unreadable global git config does not stop the sync.
   - When the remote is gone, the launch keeps the clone and reports `.failed`.

#bug #marketplace #launch
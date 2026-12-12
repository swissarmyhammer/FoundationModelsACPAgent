---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gf4myaaq62fxgs1ynwge5k
  text: 'Use Extras'' shared box (card b8sz3rr): `LockedAction<Input, Output>` (sync) and `LockedAsyncAction<Input, Output>` (`callAsFunction(_:) async`), for MarketplaceStoreTable.swift:46. There is no throwing form until a package needs one. Do not write our own struct. The Extras main id follows.'
  timestamp: 2026-12-10T17:13:43.626087+00:00
- actor: claude-code
  id: 01m9gfbf7nzeeqqha318xsqz0w
  text: |-
    Lane N, worktree FoundationModelsACPAgent-laneN, branch lane/lock-closures (from origin/watcher/one).

    Search (Sources and Tests/FoundationModelsACPAgentTestSupport; Mutex, Atomic, OSAllocatedUnfairLock, ManagedCriticalState, NSLock, os_unfair_lock, generic boxes WatchedValue/SubscriberFeed/SubscriberBuffer/BoundedTable, and each function typealias):
    Sites where the generic argument of a lock IS or directly CONTAINS a function type:
    - Sources/FoundationModelsACPAgent/Tools/MarketplaceStoreTable.swift:46 `Mutex<(@Sendable () async -> Void)?>` (optional async closure; read one time by stop(), a take that writes nil)
    - Tests/FoundationModelsACPAgentTestSupport/HarnessCleanup.swift:69 `Mutex<[@Sendable () -> Void]>` (array; append, then one take that empties it)
    No other site. No OSAllocatedUnfairLock, ManagedCriticalState or NSLock in the scope. No lock holds a function typealias directly. The tuple lock (LibraryContentCatalog.swift:333) holds no closure. WatchedValue/BoundedTable are never given a function type.
    Closures in fields of a locked State struct (safe: the struct is the generic value, no reabstraction): RunCallJoinTable State.joinObserver, AgentCallHolds State.adoptRun, SubagentMessageProjector State.inboxes, SessionAnnouncementGate Pending.send.
    FolderWatch reference: commit 9aae2bc (LockedAction + LockedClosureTests).
    Lead's order: the fix uses Extras' shared LockedAction<Input, Output> (async form asked for the lease); the fix waits for Extras' main id.
  timestamp: 2026-12-10T17:17:27.157816+00:00
- actor: claude-code
  id: 01m9gfn21n6mm04nm4kmm9bq28
  text: |-
    RED (run N1: /tmp/sah-build-remote swift test --filter 'LockedClosureDepthTests'; build complete; 2 tests, 1 failed, 1 passed).
    New suite Tests/FoundationModelsACPAgentTests/LockedClosureDepthTests.swift, note 76's form (stack depth of the stored closure at each of 101 reads, first == last).
    - The lease shape `Mutex<(@Sendable () async -> Void)?>` (MarketplaceStoreTable.swift:46): FAILS. Depths 36, 40, 44 … : FOUR frames more at each read (an async closure: two thunk pairs per read).
    - The end-action shape `Mutex<[@Sendable () -> Void]>` (HarnessCleanup.swift:69): PASSES before any fix. An array keeps its elements at the most general abstraction, so the inout of the lock does not reabstract them. The array site does not grow. The card names it a known site, so it gets the box too (one shared form), but it is not a cause of the growth.
    Next: the fix waits for the Extras main id (LockedAsyncAction for the lease, LockedAction for the end actions).
  timestamp: 2026-12-10T17:22:41.333376+00:00
- actor: claude-code
  id: 01m9gfnx5c2nzp8g8rza41s5nt
  text: 'Lead''s decision (after the red run): box ONLY the marketplace lease (MarketplaceStoreTable.swift:46, grows 4 frames per read) with Extras'' LockedAsyncAction. Keep HarnessCleanup.swift:69 (the end-actions array) as it is: LockedClosureDepthTests proves that the array does not grow. The array case stays in the test as that proof. The fix still waits for the Extras main id.'
  timestamp: 2026-12-10T17:23:09.100815+00:00
- actor: claude-code
  id: 01m9ghgqka6yr822xvn0etxthh
  text: |-
    ### implement — changed
    - evidence: commit d1f9da1c62eb23aea07f128b2fe5d2fc1aa9b690 on lane/lock-closures (pushed). 2 files: Sources/FoundationModelsACPAgent/Tools/MarketplaceStoreTable.swift (release is Mutex<LockedAsyncAction<Void, Void>?>, call `await release?(())`), Tests/FoundationModelsACPAgentTests/LockedClosureDepthTests.swift (lease case holds the box; array case stays bare as proof). Red run N1: 2 tests, 1 failed (lease +4 frames per read), 1 passed (array). No green run: the fix needs Extras >= 58b522a71e4a097e10b73e5f5e9560db94046ce9, and the base (watcher/one) pins an older Extras (before the 7589cd8 working-directory break). Lead's order: the joined set's pin lane merges this branch and runs LockedClosureDepthTests|MarketplaceStoreTable|Marketplace.
    - not done in this lane: card item 4 (compare the exit crash stack of the next joined full run with the `closure … destroy` frames) is for the coordinator's full run.
    - next: pin lane run; then /review.
  timestamp: 2026-12-10T17:55:16.714715+00:00
- actor: wballard
  id: 01m9n25k4xtwgwv4jsd0bxy31q
  text: The marketplace lease closure is in a LockedAsyncAction box; the depth test is red before and green after. Commit d1f9da1c. The exit crash is card 30w4z4s. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:15.229213+00:00
position_column: done
position_ordinal: ffffffffdf80
title: 'No closure is held bare in a lock: each one is in a small struct (note 76)'
---
FolderWatch PROVED it by a test (note 76 in /tmp/sah-shared/NOTES-for-lanes.md): a closure held bare in a generic `Mutex` grows by 2 frames on EACH read (call depth 31, 33 … 231 over 101 uses). The compiler stores the reabstraction wrapper back, so no call site can avoid it. Freeing the chain after long use overflows the stack. That is the likely cause of our signal 11 at exit (card 30w4z4s).
Work:
1. The FULL search of Sources and Tests support: `Mutex<…>`, `OSAllocatedUnfairLock<…>`, `ManagedCriticalState`, and each generic lock box or `Synchronization` wrapper whose value type is, or contains, a function type. That includes typealiases of function types, optionals, arrays and dictionaries of closures, and tuples with a closure. Known sites: MarketplaceStoreTable.swift:46 (`Mutex<(@Sendable () async -> Void)?>`) and HarnessCleanup.swift:69 (`Mutex<[@Sendable () -> Void]>`).
2. A depth test first, red: read one such lock N times, and show that the call depth of the stored closure grows (note 76's form). Then the fix, and the same test shows no growth.
3. The fix: hold a small struct (`struct Action: Sendable { let run: @Sendable () … }`) in the lock, not the bare closure, at each site, in ONE shared form if more than one site needs it.
4. Compare our exit crash stack (the SWIFT_BACKTRACE output of the next joined full run) with the alternating `closure … destroy` frames. If they match, 30w4z4s closes when we pin FolderWatch's fix (with its stop()) and this fix.
It does not hold the joined set.
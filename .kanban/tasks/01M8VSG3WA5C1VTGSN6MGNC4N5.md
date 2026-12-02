---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8vtymc6y3wt0e2rv8my5f11
  text: |-
    ### implement — stuck
    - evidence (2026-12-02):
      - The failure is not a regression. The 5 commits 3f42c53..62a1946 add no fd, pipe or process code. CI passed on 3f42c53. No other repository on runner m3u1 showed "Bad file descriptor" in its last 6 runs (Testudo coordinator).
      - Mechanism: `posix_spawn` (swift-subprocess 1.0.0-beta.1, Darwin, direct `posix_spawn`, no prefork) returned EBADF: one fd of the spawn file actions was invalid at spawn time. All 3 tests failed in the same millisecond, at their first shell spawn, about 15.78 s into the run. The runner was overloaded: tests that take under 1 s here took about 15 s.
      - Ruled out:
        - A double close that fails with EBADF. A `close()` interposer on the full suite logged 0.
        - A low fd limit. `ulimit -n 256` gives other failures ("Too many open files" in the resume tests), not this one.
        - DispatchIO cleanup closes. swift-subprocess uses none.
        - `FileHandle(closeOnDealloc: true)` + `close()`, and the `PipeTransport.close` pattern (`readabilityHandler = nil`, then `close()`). Both: 0 double closes in 700 tries.
      - Could not reproduce: 6 full runs, 2 copies at the same time, with an interposer that records the stack of the last close of each fd and prints it when `posix_spawn` returns EBADF. 0 EBADF spawns. The interposer was proven on a deliberate repro.
      - Side finding: with 2 copies at the same time, `TranscriptSearchChangesTests` (aQueuedHistoryGivesItsChange, theReconcileGivesItsRemoval) failed in both copies in 1 of 3 rounds. Probably the two processes share a path. Not this card.
    - next: the user or the coordinator decides. Options: (1) run CI once more on a runner that is not overloaded; (2) put the spawn interposer into the repository as a diagnostic tool, and run the CI tests through it, to name the closer if the failure comes back. No retry loop.
  timestamp: 2026-12-02T16:56:06.278697+00:00
- actor: claude-code
  id: 01m8w0js99rf1pwkzafgcxbj22
  text: |-
    ### close — load race, not reproduced
    - Decision (coordinator, for the user): close as a load race that did not reproduce. The CI rerun of run 46908799648 is checked one time at the end, with all sessions.
    - Evidence: see the comment above. In a new load run (two full-suite copies at once, with the spawn interposer), spawn.log has 0 "posix_spawn EBADF".
    - The interposer stays out of the repository. If the failure comes back, open a new card and add the interposer to the CI job.
  timestamp: 2026-12-02T18:34:29.545754+00:00
position_column: done
position_ordinal: ffffffd280
title: 'CI: ShellStoreSharingTests fail with "Bad file descriptor" at process launch on the runner'
---
The final CI check of main 62a1946 failed. Report from the Testudo coordinator.

## Failure
`Build & test` failed on the CI runner. 3 tests of `ShellStoreSharingTests` failed:
- `sessionBReadsTheCommandThatSessionARan` (ShellStoreSharingTests.swift:164)
- `twoWorkingDirectoriesKeepSeparateStores` (ShellStoreSharingTests.swift:184)
- `concurrentCommandsFromTwoSessionsLeaveEveryLogLineWhole` (ShellStoreSharingTests.swift:205)

The error is "Failed to launch the new process. Underlying error: Bad file descriptor". The tests pass locally.

## Do
- Find the cause. Possible causes: the file descriptors of the process launch on the runner, the sandbox, or one fd that concurrent launches share.
- Fix the cause deterministically. Do not add a retry loop.
- Add a test that fails before the fix when possible.

## Done
Push when the full local `swift test` is green. Send the sha to the Testudo coordinator.
#ci #bug #tests
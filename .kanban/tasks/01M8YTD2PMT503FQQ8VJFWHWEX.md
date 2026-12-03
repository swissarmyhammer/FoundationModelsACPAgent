---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8ywjs4t711e84gjwhvna4xn
  text: |-
    Research results:
    - A close of the harness ends the shell child. Proof: new test PromptFollowUpTests.aCloseOfTheHarnessEndsTheShellChildOfAWaitingRun (cat is alive before close, exits after close). The product kill path (ShellRunner canceler and body defer, killpg SIGKILL) works.
    - In a normal run each of these tests spawns exactly one `cat release.fifo` (pid watcher), and the cat ends at the test write. 40 runs (4 parallel x 10 rounds), 12 runs under full CPU load, and a 395-test subset gave zero leaked cats.
    - Reproduced the leak: SIGKILL of the test process (swiftpm-testing-helper) while the tests wait leaves each cat alive with ppid 1. The shell child leads its own process group (setpgid 0), so a kill of the test process does not reach it, and no atexit sweep runs. The cat waits for ever because the FIFO has no writer and the write of the test never comes. A SIGTERM did not leak (orderly exit).
    - So the product close is correct. The leak comes from a test process that ended with no teardown (a killed or crashed run). Fix goes in the test pipe helper: the test process holds a write end of each named pipe (O_CLOEXEC) until its write. When the test process dies, the kernel closes that end, and the cat reads the end of file and exits.
    - Side note: BlockingFIFO.openWriteEnd opened its write end with no O_CLOEXEC; a child that a concurrent spawn without POSIX_SPAWN_CLOEXEC_DEFAULT starts (ProcessRunner, StdioServerProcess) can inherit it and keep a reader alive.
  timestamp: 2026-12-03T21:22:18.394743+00:00
- actor: claude-code
  id: 01m8ywsmb27kh1ah198ftfcd42
  text: |-
    Implementation done (no product change; the product close is correct):
    - NamedPipe.makeDirectory now holds a write end of each pipe (BlockingFIFO.openWriteEndWithNoReader, O_CLOEXEC) until NamedPipe.write closes it. A cat thus gets the end of the pipe when the test process dies with no teardown.
    - BlockingFIFO.openWriteEnd opens with O_CLOEXEC, so no spawned child inherits the write end.
    - BlockingFIFOTests makes its pipe with no held writer (its reader test reads to the end).
    - New check helper ProcessesInDirectory (libproc cwd scan + ProcessExitWatch, 30 s limit). The four tests (own-mail, after-idle, traced-wake, CancellationTests mail) and the new close test expect that each process in the test folder exits after the close.
    - New tests: NamedPipeTests.aReaderOfANewPipeFindsAWriter (RED: read gave EOF, GREEN: EAGAIN) and PromptFollowUpTests.aCloseOfTheHarnessEndsTheShellChildOfAWaitingRun.
    - Manual proof: SIGKILL of swiftpm-testing-helper while 5 cats wait: before the fix 5 cats stayed with ppid 1; after the fix 0 cats stay.
    - Not done here: the full swift test (the test step owns it).
    - Open item outside this card: RestoreChatTemplateTests.swift line with `source` gives a deprecation warning ('source' was deprecated in macOS 27.0: renamed to 'schemaName'). This file is not in this change.
  timestamp: 2026-12-03T21:26:02.850452+00:00
- actor: claude-code
  id: 01m8ywspzkx0gk11z0pand6fm8
  text: |-
    ### implement — changed
    - evidence: 7 files — Tests/FoundationModelsACPAgentTestSupport/BlockingFIFO.swift, Tests/FoundationModelsACPAgentTests/Support/NamedPipe.swift, Tests/FoundationModelsACPAgentTests/Support/ProcessesInDirectory.swift (new), Tests/FoundationModelsACPAgentTests/NamedPipeTests.swift (new), Tests/FoundationModelsACPAgentTests/BlockingFIFOTests.swift, Tests/FoundationModelsACPAgentTests/PromptFollowUpTests.swift, Tests/FoundationModelsACPAgentTests/CancellationTests.swift. Related suites: 151 tests in 12 suites passed; no cat process stays after the run.
    - next: test (full swift test, then pgrep for `cat release.fifo`)
  timestamp: 2026-12-03T21:26:05.555898+00:00
- actor: claude-code
  id: 01m8ywz7jj437szq3tnqm1wz40
  text: |-
    ### test - green
    - evidence: `swift build --build-tests` gave "Build complete!". `swift test --skip-build` gave 3102 tests in 334 suites, 0 failures, 1 known issue (a `withKnownIssue` test, normal). `pgrep -lf 'cat release.fifo'` after the run gave an empty result.
    - fix: RestoreChatTemplateTests.swift now uses `structure.schemaName` in place of the deprecated `structure.source`.
    - warnings: the Swift code of the test and source targets has 0 warnings. The build system prints one line, "missing creator for mutated node ... mlx-swift_Cmlx.bundle". It comes from the mlx-swift dependency bundle, not from the code of this package.
    - next: review and commit.
  timestamp: 2026-12-03T21:29:06.386465+00:00
- actor: claude-code
  id: 01m8yx3m3xe0mc3yrsrycxdjyd
  text: |-
    ### review — findings
    - evidence: review sha HEAD~1..HEAD (f8766cdf), 2 findings — Tests/FoundationModelsACPAgentTests/Support/NamedPipe.swift:65, Tests/FoundationModelsACPAgentTests/Support/ProcessesInDirectory.swift:91
    - next: Do the 2 findings in the section "Review Findings (2026-12-03 15:29)". Then do the review again.
  timestamp: 2026-12-03T21:31:30.301674+00:00
- actor: claude-code
  id: 01m8yx45rejspjzcfcwvs8q0mw
  text: |-
    ### finish iteration 1 — findings
    - implement: changed — 7 files (BlockingFIFO, NamedPipe, ProcessesInDirectory, NamedPipeTests, BlockingFIFOTests, PromptFollowUpTests, CancellationTests)
    - test: green — swift test, 3102 tests, 1 expected known issue; no `cat release.fifo` stays alive
    - commit: f8766cdf
    - review: findings — Tests/FoundationModelsACPAgentTests/Support/NamedPipe.swift:65, Tests/FoundationModelsACPAgentTests/Support/ProcessesInDirectory.swift:91
  timestamp: 2026-12-03T21:31:48.366201+00:00
- actor: claude-code
  id: 01m8yxdjgjs76f1v0q08ye5ay7
  text: |-
    Findings of review 2026-12-03 15:29 done (TDD):
    - NamedPipe.swift: the `defer { closeHeldWriteEnd(at: pipe) }` is now the first line, before the open. A new overload `write(_:toPipeAt:whileTheReaderWaits:)` calls a body after a reader opened the pipe and before the write, and gives its value. `write(_:toPipeAt:)` calls it with an empty body. The held write end closes on each exit: a failed open, a failed body, a failed write.
    - New test NamedPipeTests.aFailedOpenOfAWriteClosesTheHeldWriteEnd: a cancelled write (its open fails), then a reader reads the end of the pipe. RED: the read gave EAGAIN (the held writer stayed). GREEN after the defer move.
    - ProcessesInDirectory.swift: allPids, pids(workingIn:), waitForExitOfEach and eachExited now throw ProcessListError.unreadable(errno:) when the count or the list of proc_listallpids fails. A seam `PidLister` (default proc_listallpids) lets a test give a failing lister. The unused `pidSize` is gone (the buffer size now comes from withUnsafeMutableBytes).
    - New suite ProcessesInDirectoryTests (3 tests): a failed count is an error, a failed list is an error, eachExited fails with an error. RED: each gave [] or true with no error.
    - Each caller now asserts a non-empty process list: own-mail, after-idle and traced-wake (PromptFollowUpTests, through a new helper `release(_:)`) and CancellationTests mail read the pids of the test folder in the body of the write, while the cat waits, and expect `!waitingChildren.isEmpty`. The close test reads with `try`. A read after the write would be a race (the cat can exit at once), thus the read is in the write.
    - Not changed: workingDirectory(of:) still gives nil for a process that this user cannot read (root processes give EPERM). This is per process and documented; a throw there would fail each scan.
  timestamp: 2026-12-03T21:36:56.338386+00:00
- actor: claude-code
  id: 01m8yxdtvwydchkrwt8a1neq6a
  text: |-
    ### implement — changed
    - evidence: 6 files — Tests/FoundationModelsACPAgentTests/Support/NamedPipe.swift, Tests/FoundationModelsACPAgentTests/Support/ProcessesInDirectory.swift, Tests/FoundationModelsACPAgentTests/ProcessesInDirectoryTests.swift (new), Tests/FoundationModelsACPAgentTests/NamedPipeTests.swift, Tests/FoundationModelsACPAgentTests/PromptFollowUpTests.swift, Tests/FoundationModelsACPAgentTests/CancellationTests.swift. `swift build --build-tests` gave "Build complete!" with 0 warnings. Related suites (NamedPipeTests, ProcessesInDirectoryTests, BlockingFIFOTests, PromptFollowUpTests, CancellationTests): 31 tests in 6 suites passed. Other NamedPipe.write callers (AgentsToolTests, MailDeliveryPauseTests, MailPauseResumeTests): 30 tests in 3 suites passed. `pgrep -lf 'cat release.fifo'` after each run gave nothing.
    - next: test, then review again.
  timestamp: 2026-12-03T21:37:04.892924+00:00
- actor: claude-code
  id: 01m8yxj9xbcj33vvrsem08pyha
  text: |-
    ### test - green
    - evidence: swift build --build-tests gave "Build complete!" with 0 code warnings. swift test --skip-build ran 3106 tests in 335 suites: 0 failures, 1 known issue (the expected withKnownIssue). pgrep -lf 'cat release.fifo' gave no output.
    - next: review (iteration 2).
  timestamp: 2026-12-03T21:39:31.371963+00:00
- actor: claude-code
  id: 01m8yxpbqzgc2g23sbhfy4dhcv
  text: |-
    ### review — findings
    - evidence: review sha HEAD~1..HEAD (1e5f6f64). The 2 findings of 15:29 are fixed: NamedPipe.write sets the defer before the open; ProcessesInDirectory throws ProcessListError.unreadable when the list fails. 2 new findings: Tests/FoundationModelsACPAgentTests/CancellationTests.swift:294 (reuse/reuse), Tests/FoundationModelsACPAgentTests/NamedPipeTests.swift:48 (test-integrity/no-test-cheating). Counts: 2 confirmed, 4 refuted.
    - next: fix the 2 open items of the section "Review Findings (2026-12-03 15:39)", commit, and review again.
  timestamp: 2026-12-03T21:41:44.319531+00:00
- actor: claude-code
  id: 01m8yxq1mnf8tyrf5zyqgs64e2
  text: |-
    ### finish iteration 2 — findings
    - implement: changed — 6 files (NamedPipe, ProcessesInDirectory, ProcessesInDirectoryTests new, NamedPipeTests, PromptFollowUpTests, CancellationTests)
    - test: green — swift test, 3106 tests, 1 expected known issue; no `cat release.fifo` stays alive
    - commit: 1e5f6f64
    - review: findings — Tests/FoundationModelsACPAgentTests/CancellationTests.swift:294, Tests/FoundationModelsACPAgentTests/NamedPipeTests.swift:48
  timestamp: 2026-12-03T21:42:06.741653+00:00
- actor: claude-code
  id: 01m8yy4tspp6qsyz1xrpxbp1py
  text: |-
    Findings of review 2026-12-03 15:39 (TDD):
    - New shared function NamedPipe.release(_:throughPipeNamed:in:) in Support/NamedPipe.swift. It writes the release text and reads ProcessesInDirectory.pids while the reader waits. PromptFollowUpTests.release(_:) and the CancellationTests mail test now call it. No other caller has the write-and-list shape (AgentsToolTests and MailDeliveryPauseFixture only write).
    - New test NamedPipeTests.aReleaseListsTheReaderThatWaitsOnThePipe: a /bin/cat in the directory reads the pipe, and the release lists its pid. RED: compile error (no member release). GREEN after the add.
    - NamedPipeTests.aFailedOpenOfAWriteClosesTheHeldWriteEnd: `_ = await write.result` is now `await #expect(throws: CancellationError.self) { try await write.value }`. The open of a cancelled task throws CancellationError (Task.checkCancellation or Task.sleep). No other discard is in that file.
    - Discovery: the first run of the related suites after the change gave 32 tests, 1 issue. The output that named the issue was cut, and 20 runs after it all passed. Thus the cause is not known.
  timestamp: 2026-12-03T21:49:38.486961+00:00
- actor: claude-code
  id: 01m8yy5smz8cchkncbej3vbh6g
  text: |-
    ### implement — changed
    - evidence: 4 files — Tests/FoundationModelsACPAgentTests/Support/NamedPipe.swift, Tests/FoundationModelsACPAgentTests/NamedPipeTests.swift, Tests/FoundationModelsACPAgentTests/PromptFollowUpTests.swift, Tests/FoundationModelsACPAgentTests/CancellationTests.swift. `swift build --build-tests` gave "Build complete!" with 0 warnings. Related suites (NamedPipeTests, ProcessesInDirectoryTests, BlockingFIFOTests, PromptFollowUpTests, CancellationTests): 32 tests in 6 suites. The first run gave 1 issue (the output that named it was cut). The next 20 runs passed with 0 issues. No `cat release.fifo` process stays alive. Both findings of 15:39 are checked.
    - next: test (full swift test; look for the cause of the 1 issue of the first run), then review again.
  timestamp: 2026-12-03T21:50:10.079727+00:00
- actor: claude-code
  id: 01m8yygkpetnfrvbdey21nep6f
  text: |-
    ### test - green (iteration 3)
    - build: swift build --build-tests gave "Build complete!". The only warning is the mlx-swift bundle line "missing creator for mutated node". It is a dependency build-system line. 0 code warnings.
    - full run: swift test --skip-build gave 3107 tests in 335 suites passed, 0 failures, 1 known issue (the expected withKnownIssue). The output has 0 lines with "recorded an issue".
    - repeat runs: the 5 related suites (NamedPipeTests, ProcessesInDirectoryTests, BlockingFIFOTests, PromptFollowUpTests, CancellationTests) ran 15 times. Each run: 32 tests in 6 suites passed. 0 lines with "recorded an issue" in all 15 files. The issue from the implement step did not show again.
    - pgrep -lf 'cat release.fifo' after the runs: empty. No process was killed.
    - full output of each run is in the scratchpad: build.txt, full.txt, rel1.txt to rel15.txt.
    - next: review.
  timestamp: 2026-12-03T21:56:04.430915+00:00
- actor: claude-code
  id: 01m8yyk9pntvqrkc4gqc17wjrm
  text: |-
    ### review — clean
    - evidence: review sha HEAD~1..HEAD (commit 8b49bc68). 0 findings, 0 confirmed, 0 refuted. 7 checks ran, 0 failed. 4 files reviewed. The 2 findings of the section "Review Findings (2026-12-03 15:39)" are checked and the engine found no new findings.
    - next: none. The card moved to done.
  timestamp: 2026-12-03T21:57:32.501621+00:00
- actor: claude-code
  id: 01m8yykpd7j8k1a1cz7gf737gd
  text: |-
    ### finish iteration 3 — clean
    - implement: changed — 4 files (NamedPipe, NamedPipeTests, PromptFollowUpTests, CancellationTests)
    - test: green — swift test, 3107 tests, 1 expected known issue; related suites 15 of 15 runs passed; no `cat release.fifo` stays alive
    - commit: 8b49bc68
    - review: clean — 0 findings; card moved to done
  timestamp: 2026-12-03T21:57:45.511290+00:00
position_column: done
position_ordinal: ffffffdb80
title: PromptFollowUpTests and CancellationTests leave `cat release.fifo` processes after the run
---
## Fault
After a full `swift test` (2026-12-03), 9 `cat release.fifo` shell processes stay alive. Their working folders are from these tests:
- PromptFollowUpTests-after-idle (x3)
- PromptFollowUpTests-own-mail (x3)
- PromptFollowUpTests-traced-wake (x2)
- CancellationTests-mail (x1)

Each process waits for a writer on a named pipe that the test made. They stay until a person ends them with `pkill`. Over many runs they accumulate.

## Task
- [x] Find why the run of each test is not ended at the close of the harness (the run is not cancelled, or the cancel does not end the shell child).
- [x] Fix it in the product if a closed agent leaves a shell child alive. Otherwise, the test writes to the pipe or ends the run before its end.
- [x] Add a check: after these suites, no shell child with a working folder of the test stays alive.
- [x] The full `swift test` passes, and `pgrep -f 'cat release.fifo'` finds nothing.

## Review Findings (2026-12-03 15:29)

> Scope: `review sha HEAD~1..HEAD` — reviewed the diffs only — lines this change added or modified. 8 file(s) reviewed, 2 not reviewed.

> 2 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 2 file(s)

- [x] `Tests/FoundationModelsACPAgentTests/Support/NamedPipe.swift:65` `completeness/invariant-propagation` — The `defer { closeHeldWriteEnd(at: pipe) }` is registered only after `BlockingFIFO.openWriteEnd` returns. If that open throws (for example `BlockingFIFOError.noReader` after the time limit, or a cancel), the write end that `makeDirectory` holds for this pipe is never closed. The reader then stays blocked until the test process exits, which is the hang this change is meant to prevent. Move the `defer { closeHeldWriteEnd(at: pipe) }` line above the `let handle = try await BlockingFIFO.openWriteEnd(at: pipe)` line, so the held write end is closed on every exit path, including an open failure. Consider adding a test where the open of `NamedPipe.write` fails and asserting that the reader gets end of file.
- [x] `Tests/FoundationModelsACPAgentTests/Support/ProcessesInDirectory.swift:91` `test-integrity/no-test-cheating` — When the process list cannot be read, allPids returns an empty list. pids(workingIn:) then returns no pid, and eachExited returns true. A test that calls eachExited after a close passes even when the list failed and no exit was proven. The same applies to the guard at line 88. This is a swallowed failure: the test passes whether or not the shell child exited. Make allPids throw, or return an optional, when proc_listallpids fails. Then eachExited must fail (return false or throw) when the list cannot be read. Do the same for the count check at line 88. Also consider asserting a non-empty process list in each caller, as the new close test does, so an empty list cannot pass silently.

## Review Findings (2026-12-03 15:39)

> Scope: `review sha HEAD~1..HEAD` — reviewed the diffs only — lines this change added or modified. 6 file(s) reviewed, 2 not reviewed.

> 2 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 2 file(s)

- [x] `Tests/FoundationModelsACPAgentTests/CancellationTests.swift:294` `reuse/reuse` — The new block writes the release text into the named pipe and reads the pids of the working directory in one `NamedPipe.write(...) { try ProcessesInDirectory.pids(...) }` call. The same call pattern already exists as the private helper `release(_:)` in PromptFollowUpTests, which PromptFollowUpTests calls three times. This copy re-spells the pattern instead of calling a shared helper, so a later change to the release protocol has to be made in two places. Move the release-and-list step into one shared test support function (for example beside `NamedPipe` or `ProcessesInDirectory` in Tests/FoundationModelsACPAgentTests/Support/). Let `release(_:)` in PromptFollowUpTests and the new block in CancellationTests both call it. Keep the pipe name and release text as parameters so each suite still owns its own data.
- [x] `Tests/FoundationModelsACPAgentTests/NamedPipeTests.swift:48` `test-integrity/no-test-cheating` — The test discards the result of the write it starts (`_ = await write.result`). The error that the write throws is swallowed, and the test never asserts that the write failed. The test would pass if the write succeeded, and its name says the open must fail. Assert the outcome of the write explicitly, for example `#expect(throws: CancellationError.self) { try await write.value }` or check that `write.result` is a failure, so the test proves the open failed and does not discard the error.

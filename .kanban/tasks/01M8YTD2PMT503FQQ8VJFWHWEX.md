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
position_column: doing
position_ordinal: '80'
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
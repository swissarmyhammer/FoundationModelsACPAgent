---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m95ph41150gmtyp6911e0qer
  text: 'Timing test fault under load. Test: ShellCompositionTests.aScriptedToolPromptSendsNoPermissionRequest (Tests/FoundationModelsACPAgentTests/ShellCompositionTests.swift). In the full run (3154 tests, 171 s, other sessions kept the load high) the test ran 16.568 s and failed: prompt.txt did not exist after runPrompt returned (NSCocoaErrorDomain 260). Run alone (swift test --skip-build --filter ShellCompositionTests): 3 tests passed in 0.588 s. The test reads the file of the shell command right after the prompt ends, so the test does not wait for the command under load. Fix needs a wait on the signal that the shell command is done, not on a clock.'
  timestamp: 2026-12-06T12:51:13.569016+00:00
- actor: claude-code
  id: 01m95prs4v1nqac5v62qs78s41
  text: 'Fixed: ShellCompositionTests.aScriptedToolPromptSendsNoPermissionRequest. Cause: a runCode call goes to the background when its snippet takes longer than the settle period (6 s), so under load the prompt ended before the shell command ended and prompt.txt was not yet on disk. Fix: after runPrompt, the test waits on awaitIdle() of the routed session (the registry has no open lease, no clock). Full swift test --skip-build after the fix: 3154 tests, 342 suites, passed, 1 known issue (HarnessSmokeTests, existing). The other seven tests of this card are in other files and are not fixed here.'
  timestamp: 2026-12-06T12:55:24.571462+00:00
- actor: claude-code
  id: 01m95qkqz3bgy5tqpx57kq2ak5
  text: 'Research (implement step). The log of run 1 is in the scratchpad of the session (full.log). The state trace of PromptFollowUpTests.theWakeOnRunMailAfterThePromptIsInTheTraceOfThePrompt shows that the runCode call went to the background ("Running in the background") and then failed: "The snippet failed: __tool10: Failed to launch the new process. Underlying error: Bad file descriptor". That text comes from swift-subprocess (SubprocessError.spawnFailed): posix_spawn of the shell child gave EBADF. Thus the cause of that failure is not the settle period: the shell child did not start. An EBADF from posix_spawn tells that a descriptor of the file actions was closed by other code of the test process (a stale close of a reused descriptor number). The other failures of run 1 and run 2 also need a child process (sh, mcp-test-server), so the same spawn fault can explain them, but their logs show no trace. Facts about the timing: inner tools.shell.execute calls run to completion (Multitool ^6nnykct); only the outer runCode call goes to the background, after 6 s of real time (ToolMount.defaultInlineSettleGrace). The comments "the shell gives its pending answer at once" in the tests are stale. MCP servers of a session connect with one attempt and a real-time limit of 10 s (MCPComposition.connectBackoffPolicy).'
  timestamp: 2026-12-06T13:10:08.099809+00:00
- actor: claude-code
  id: 01m95sdqs0db0szte53pgs7dvn
  text: |-
    ### implement — changed
    - cause: the test process held more than OPEN_MAX (10240) descriptors. macOS posix_spawn_file_actions_adddup2 refuses a descriptor of 10240 or more with EBADF (C probe: adddup2 of fd 10300 gives 9), so the spawn of sh or mcp-test-server failed ("Failed to launch the new process. Underlying error: Bad file descriptor", the trace of PromptFollowUpTests in run 1). Each of the eight failures needs a child process (prompt.txt not written, no stderr token, no shell history match, no MCP tool, no MCP server, no cat reader). A full run starts each test at the same time, and under load each test lives longer, so more descriptors are open together. Measured: the 8 card suites (36 tests) together peak at 359 open descriptors, about 10 for each test; 3146 tests together can pass 10240.
    - checked and not a cause: no idle comes before the prompt in ShellSessionOwnerTests (probe: idle count 0 before and after the prompt), so its wait is correct. Inner tools.shell.execute calls run to their end (Multitool ^6nnykct); the runCode call goes to the background after 6 s of real time, and each pipe test waits on a signal for that.
    - fix (commit 87f2bdf4, worktree branch worktree-agent-a8abb8a7934aaff9c): HarnessTestGate (slots and a queue, no clock); ClosesHarnessesTrait holds one slot of the shared gate (64 slots) for each test. Remove the real-time limit of 1 minute in RestoreChatTemplateTests (the failed one) and in RestoredUsageUpdateTests, because a time limit counts the wait for a slot. Correct the stale "pending answer at once" comments. New tests: HarnessTestGateTests (4).
    - evidence: swift test --skip-build --filter "HarnessTestGateTests|RestoredUsageUpdateTests|<8 card suites>" 5 runs at load 53 to 107: 42 tests in 10 suites passed each time, 0 issues. Build has no compiler warnings.
    - new card: ^s2y8y83 (the production agent has no guard against the same EBADF limit).
    - next: subtask 2 (two full swift test runs under load) runs in the main tree after the merge. That run is the proof that the gate keeps the descriptors below the limit.
  timestamp: 2026-12-06T13:41:48.448971+00:00
position_column: doing
position_ordinal: '8280'
title: Eight tests fail only in a full swift test run under a high machine load
---
## Problem
Found during ^npefbgv. Two full `swift test --skip-build` runs on main acfad1ed (load average 30 to 120 from other sessions) ended with different failures. Each failing test passes when it runs alone.

Run 1 (330 s): aScriptedToolPromptSendsNoPermissionRequest (ShellCompositionTests: prompt.txt not found), theWakeOnRunMailAfterThePromptIsInTheTraceOfThePrompt (PromptFollowUpTests: the run settled before the condition), theBoundedRowsKeepEachWrittenByte (ExecuteProgressRowsTests: tokens.count == 1), aCommandAfterAModelSlotSwitchRecordsTheACPSessionID (ShellSessionOwnerTests), theRequestsOfASessionGoToItsOwnerAndOnlyAUserDeviceTakesIt (SessionOwnerTests: the run settled before the condition), aRestoreWithAnUndeliveredBackgroundRunKeepsItsRunEventsAtTheEnd (RestoreChatTemplateTests: time limit of 60 s).

Run 2 (221 s): theMCPServersOfASessionGetItsPresenceAlsoAfterResume (UserPresenceTests: presences.recorded == [recordedPresence]), thePauseReachesTheClientBeforeTheIdleAndStaysInTheHistory (MailDeliveryPauseTests: no reader opened the named pipe in 120 s).

Two of them end with "the run settled before the condition came". The settle period of a call is real time (6 s), so a slow machine can change the order.

## Change
- [x] Find the timing cause of each failure and correct it.
- [ ] Two full `swift test` runs under load are green.
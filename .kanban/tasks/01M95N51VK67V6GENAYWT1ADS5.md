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
- actor: claude-code
  id: 01m95w88qhp78a5hf30cebt78e
  text: |-
    ### review — findings
    - evidence: review sha 87f2bdf4~1..87f2bdf4 (2 confirmed, 4 refuted) and review sha b598207c~1..b598207c (1 confirmed, 0 refuted). 2 open findings: Tests/FoundationModelsACPAgentTestSupport/HarnessCleanup.swift:124, Tests/FoundationModelsACPAgentTestSupport/HarnessTestGate.swift:155. 1 finding dropped by the written skill rule (it asks to refactor a test that already existed): Tests/FoundationModelsACPAgentTests/TimedReadTests.swift:60.
    - next: correct the two open findings, commit, and review that commit again.
  timestamp: 2026-12-06T14:31:14.929061+00:00
- actor: claude-code
  id: 01m95x3zhedrt0fb5t9eb9wv01
  text: |-
    Research and design (implement step, findings of 2026-12-06 08:28).
    - Finding 1: the slot now goes to the harness factories. Each factory of AgentClientHarness (make(wire:), makeRecording(wire:), makeRecording(agent:...)) first calls HarnessRegistry.holdSlotOfCurrentTest(). The registry of the test takes one slot of its gate at the first harness. Each later harness of the same test uses that slot (a SlotQueue of width 1 in the registry lets one factory at a time do the take, so two factories that run at the same time take one slot only). The trait makes the registry and releases the slot with a defer when the test ends, also on a throw (after closeAll). A test never waits for a second slot while it holds one, so the tests of the gate cannot wait for each other. A nested trait scope also takes one slot only, because the slot is taken lazily. No clock.
    - A factory with no registry (no .closesHarnesses) cannot release a slot when the test ends, because Swift Testing has no end hook without a trait. Such a call records an issue (Issue.record), so no suite can leave out the trait. Suites that made harnesses with no trait, found with grep over each harness factory and fixture: ScheduledAgentWorkSiteTests, DiscardedPromptTests, SessionTagResumeTests, SessionSettingsStoreTests (unit), and ToolCallingTests, SkillTriggerTests (IntegrationTests, through LiveAgent.makeHarness). Each got .closesHarnesses.
    - makeRecording(agent:) does not throw, and about 60 call sites call it with no try. Thus holdSlot does not throw: a task that is cancelled before it gets the slot goes on with no slot, and releaseSlot then gives nothing back.
    - Finding 2: new shared type SlotQueue (Tests/FoundationModelsACPAgentTestSupport/SlotQueue.swift): a FIFO counting semaphore with tryAcquire, a cancellable acquire(whenQueued:), and release. HarnessTestGate is now an enum with width (64) and shared (a SlotQueue). ScriptedPassCounter uses a SlotQueue of width 1 as its model lock; its LockState, admit and removeWaiter are gone. The waiting count keeps the old meaning (it counts up only when tryAcquire fails).
    - Not checked: swift build --build-tests --package-path IntegrationTests fails before my files, in Sources/FoundationModelsACPAgent/Tools/ToolCatalog.swift ("cannot find type 'CodeContextGraph' in scope"). The integration package resolved FoundationModelsRules at a new main, so this is dependency drift and not caused by this change. The two integration edits only add .closesHarnesses to @Suite(.serialized), and the files already import FoundationModelsACPAgentTestSupport.
  timestamp: 2026-12-06T14:46:23.022795+00:00
- actor: claude-code
  id: 01m95x443ykg065s9mhneay4dy
  text: |-
    ### implement — changed
    - evidence: 13 files. New: Tests/FoundationModelsACPAgentTestSupport/SlotQueue.swift. Changed: Tests/FoundationModelsACPAgentTestSupport/{HarnessTestGate,HarnessCleanup,Harness,QueuedScriptedModel}.swift; Tests/FoundationModelsACPAgentTests/{HarnessTestGateTests,Support/ClosesHarnessesTraitTests,ScheduledAgentWorkSiteTests,DiscardedPromptTests,SessionTagResumeTests,SessionSettingsStoreTests}.swift; IntegrationTests/Tests/FoundationModelsACPAgentIntegrationTests/{ToolCallingTests,SkillTrigger/SkillTriggerTests}.swift. RED: ClosesHarnessesTraitTests/aHarnessMadeOutsideTheScopeRecordsAnIssue failed before the change ("Known issue was not recorded"). swift build --build-tests: Build complete!, 0 warnings from Sources/Tests. swift test --skip-build --filter (HarnessTestGateTests, ClosesHarnessesTraitTests, QueuedScriptedModelTests, CancellationTests, PromptExecutionTests, the 8 card suites, the 4 unit suites that got the trait) 3 runs at load 25 to 36: 121 tests in 18 suites passed each time, 1 known issue (the new test). Both findings are checked.
    - next: review, then the full swift test runs under load (subtask 2).
  timestamp: 2026-12-06T14:46:27.710925+00:00
- actor: claude-code
  id: 01m95zqxq5rz4vhxb5twj8m0tv
  text: |-
    ### review — findings
    - evidence: review sha 1a4047df~1..1a4047df — 1 finding (confirmed 1, refuted 5): Tests/FoundationModelsACPAgentTestSupport/HarnessTestGate.swift:30 `swift/access-control`. The two items of 2026-12-06 08:28 are checked.
    - next: implement the 2026-12-06 09:28 item, then run the review again.
  timestamp: 2026-12-06T15:32:13.669776+00:00
- actor: claude-code
  id: 01m95zwjzspjy9ntv4p2wzgd28
  text: 'Implement step (finding of 2026-12-06 09:28). The finding shows one cause: `public` on new members of the support target that no other module reads. I examined each new member of SlotQueue.swift, HarnessTestGate.swift, HarnessCleanup.swift and the Harness.swift changes against Tests/ and IntegrationTests/Tests (grep, outside Tests/FoundationModelsACPAgentTestSupport). Now internal: HarnessTestGate.width, HarnessRegistry.init(gate:), HarnessRegistry.holdSlotOfCurrentTest(), HarnessRegistry.holdSlot(), HarnessRegistry.releaseSlot(). Only code in the support target calls them (the trait and the factories of AgentClientHarness). Still public, because the test target uses them: SlotQueue and all its members (HarnessTestGateTests calls init(width:), tryAcquire, acquire(whenQueued:), release), HarnessTestGate.shared (the default argument of the public ClosesHarnessesTrait.init(gate:)), ClosesHarnessesTrait.init(gate:) (HarnessTestGateTests). The Harness.swift changes add no new public member. I used the implicit internal, because the project has no explicit `internal` keyword in Sources or Tests. Subtask "Two full swift test runs under load are green" is ticked: two full runs at a6ceafb9 were green (3167 tests each), as the orchestrator reported.'
  timestamp: 2026-12-06T15:34:46.521450+00:00
- actor: claude-code
  id: 01m95zwnjamma57df84ndrs0b6
  text: |-
    ### implement — changed
    - evidence: 2 files — Tests/FoundationModelsACPAgentTestSupport/HarnessTestGate.swift, Tests/FoundationModelsACPAgentTestSupport/HarnessCleanup.swift. swift build --build-tests: Build complete!, 0 warnings from Sources/Tests. swift test --skip-build --filter "HarnessTestGateTests|ClosesHarnessesTraitTests": 11 tests in 2 suites passed, 1 known issue (aHarnessMadeOutsideTheScopeRecordsAnIssue, expected). The 09:28 finding and subtask 2 are checked. 0 open items on the card.
    - next: commit, then review again.
  timestamp: 2026-12-06T15:34:49.162301+00:00
- actor: claude-code
  id: 01m95zzvkag299x3v802swzehm
  text: |-
    ### review — clean
    - evidence: review sha 276eb562~1..276eb562 — 0 findings (attempted 7, confirmed 0, refuted 0, failed 0); 2 files reviewed (HarnessCleanup.swift, HarnessTestGate.swift); .kanban/ excluded by .reviewignore. All 3 prior findings are checked.
    - next: none. The task is in done.
  timestamp: 2026-12-06T15:36:33.642740+00:00
- actor: claude-code
  id: 01m96009wrfzemq6rb0gwpw6fp
  text: |-
    ### finish iteration — clean
    - implement: changed — gate slot in each harness factory, SlotQueue, test fixes for load; then access fix
    - test: green — full swift test --skip-build two times, 3167 tests each (Router 7d6f637a); access fix: build clean, gate tests pass
    - commit: 74d4d3e3, d16ce904, 1a4047df, 276eb562 (local main)
    - review: clean — 0 new findings, all 3 prior findings checked; task in done
  timestamp: 2026-12-06T15:36:48.280613+00:00
position_column: done
position_ordinal: ffffffe280
title: Eight tests fail only in a full swift test run under a high machine load
---
## Problem
Found during ^npefbgv. Two full `swift test --skip-build` runs on main acfad1ed (load average 30 to 120 from other sessions) ended with different failures. Each failing test passes when it runs alone.

Run 1 (330 s): aScriptedToolPromptSendsNoPermissionRequest (ShellCompositionTests: prompt.txt not found), theWakeOnRunMailAfterThePromptIsInTheTraceOfThePrompt (PromptFollowUpTests: the run settled before the condition), theBoundedRowsKeepEachWrittenByte (ExecuteProgressRowsTests: tokens.count == 1), aCommandAfterAModelSlotSwitchRecordsTheACPSessionID (ShellSessionOwnerTests), theRequestsOfASessionGoToItsOwnerAndOnlyAUserDeviceTakesIt (SessionOwnerTests: the run settled before the condition), aRestoreWithAnUndeliveredBackgroundRunKeepsItsRunEventsAtTheEnd (RestoreChatTemplateTests: time limit of 60 s).

Run 2 (221 s): theMCPServersOfASessionGetItsPresenceAlsoAfterResume (UserPresenceTests: presences.recorded == [recordedPresence]), thePauseReachesTheClientBeforeTheIdleAndStaysInTheHistory (MailDeliveryPauseTests: no reader opened the named pipe in 120 s).

Two of them end with "the run settled before the condition came". The settle period of a call is real time (6 s), so a slow machine can change the order.

## Change
- [x] Find the timing cause of each failure and correct it.
- [x] Two full `swift test` runs under load are green.

## Review Findings (2026-12-06 08:28)

> Scope: `review sha 87f2bdf4~1..87f2bdf4` — reviewed the diffs only — lines this change added or modified. 8 file(s) reviewed, 0 not reviewed.
> Scope: `review sha b598207c~1..b598207c` — reviewed the diffs only — lines this change added or modified. 12 file(s) reviewed, 2 not reviewed (`.kanban/`, excluded by `.reviewignore`).
> Dropped by the written rule of the review skill (findings that ask to refactor tests that already existed): `Tests/FoundationModelsACPAgentTests/TimedReadTests.swift:60` `reuse/reuse` — it tells you to extract a shared cancel-wait helper and call it from the existing test aThrowingStepBeforeTheRequestCancelsTheRead too.

- [x] `Tests/FoundationModelsACPAgentTestSupport/HarnessCleanup.swift:124` `completeness/invariant-propagation` — The gate is taken only inside ClosesHarnessesTrait.provideScope. A test that uses a harness but does not carry .closesHarnesses takes no slot, so it still holds its file descriptors while the gate is full. The limit therefore covers only the opted-in suites, not every test with harnesses, which is the stated purpose of the change. Decide whether the gate must cover every harness-making test. If it must, move the slot to where a harness is first made (for example into HarnessRegistry.current use or the harness factory), or add .closesHarnesses to the listed suites. If the opt-in is intended, state in the claim and the doc comment that only trait suites are limited, and record the remaining suites as a follow-up task.
- [x] `Tests/FoundationModelsACPAgentTestSupport/HarnessTestGate.swift:155` `reuse/reuse` — withdraw() removes a cancelled waiter from the queue by its token. This is the same removal that ScriptedPassCounter.removeWaiter() does, and the match is close. Use one shared removeWaiter. It belongs with the shared lock type in the first finding.

## Review Findings (2026-12-06 09:28)

> Scope: `review sha 1a4047df~1..1a4047df` — reviewed the diffs only — lines this change added or modified. 15 file(s) reviewed, 2 not reviewed.

> 2 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 2 file(s)

- [x] `Tests/FoundationModelsACPAgentTestSupport/HarnessTestGate.swift:30` `swift/access-control` — `HarnessTestGate.width` is `public`, but nothing outside this file reads it. It is used only to build `shared` in the same enum. Making it public adds API that no caller uses. Remove `public` and keep `width` `internal`. `shared` stays `public`, because the default argument of `ClosesHarnessesTrait.init(gate:)` reads it from the test target.

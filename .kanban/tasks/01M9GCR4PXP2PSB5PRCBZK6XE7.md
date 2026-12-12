---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gcykjg7pq5db6j6tc3qeam
  text: |-
    Agents card 01M9GCP00Z (in work) has two parts:
    (1) a cancel path for build, load, reload and rootAgent: `coordinator.cancel()` on the caller's cancel, and CancellationError at once; `AgentReloadLoop.stop` no longer waits without an end;
    (2) each ConflictVersionPresenter removed at stop and at deinit, with a test that N registries on one root go back to 0 presenters, and a fix if it leaks.
    Pin its main id with the pin lane (or after it). Lane U does our side.
  timestamp: 2026-12-10T16:35:28.464098+00:00
- actor: claude-code
  id: 01m9gd8wz135xxz0qw1g155k9g
  text: |-
    Lane U research (worktree ../FoundationModelsACPAgent-laneU, branch lane/read-ends from origin/watcher/one).

    CAUSE (from /tmp/sah-shared/testudoapp-dump-83034.txt; the dump has NO native thread stacks, its THREADS section only maps 18 threads to tasks; process 83034 is gone, so no sample):
    - 14 tasks wait in BlockingFileReads.read, 12 of them cancelled (395370, 396558, 397669, 397984, 398362, 398780, 399389, 399775, 402334, 403247, 403538, 403620); 404235 and 404603 not cancelled.
    - 5 tasks RUN on threads with resume function AgentRegistry.build() (405037, 405263, 404920, 405928, 405938): a coordinated read holds its thread and does not end. So the reads block; it is not only a queue without threads (m3u1 kern.wq_max_constrained_threads = 160).
    - 4 cancelled shutdown tasks (378890, 377132, 376894, 376677) wait in AgentReloadLoop.stop <- AgentRegistry.stopWatching <- ProcessSchedules.stop <- RoutedACPAgent.shutdown: stop awaits the request task, which runs registry.reload() -> build (a coordinated read on the cooperative pool). Agents' code.
    - Presenters: none in our code or TestudoKit. Only Agents' ConflictVersionPresenter (FileVersionConflictSource), one per watched root per watching registry, own serial OperationQueue, no relinquish/save method. TestudoKit passes no agentConflictVersions, so it gets the real source. About 92 AgentReloadLoop forwarding tasks are live.
    - Our share: ProcessSchedules.make builds AgentRegistry(layers:watchService:) with NO conflict source, so the scheduler registry of each agent uses FileVersionConflictSource even when the host gives InertConflictVersionSource. Fix in this lane.
    - The NSFileCoordinator is a local in Agents' FileCoordination.run: our code cannot call cancel() on it. Lead asks Agents for a cancel path.

    STEP 3 list (blocking work in a continuation or on a dispatch queue, Sources):
    - Agent/BlockingFileReads.swift read(_:) and withReadExecutor(_:) - session open path: fixed in this lane.
    - Configuration/GatedStubModel.swift StubChunkGate.waitForNextChunk - blocking open/read of a named pipe in queue.async inside withCheckedContinuation, no cancel path. Stub model of the scripted test configuration (prompt path), not the session open or shutdown path: listed, not changed.
    - Import/LocalExternalSessionFileSystem.swift stop() - FSEventStreamStop on a global queue, no continuation, nothing awaits it: no wait.
    - acp-agent/EditorLauncher.swift open(_:with:) - Process.waitUntilExit in the CLI, synchronous, no continuation.
  timestamp: 2026-12-10T16:41:05.761876+00:00
- actor: claude-code
  id: 01m9gf5f2g876z7qsa2my23dyy
  text: |-
    Implementation (lane U):
    - BlockingFileReads.read and withReadExecutor now throw CancellationError AT ONCE on cancel (withTaskCancellationHandler + FirstResult, a lock-based one-shot box; first give wins, the late result is dropped). withReadExecutor runs the operation in Task(executorPreference:), cancels it on cancel, and runs afterLateResult when the late result is dropped (loadedAgentRegistry stops the late registry's watch).
    - SessionAgentResolution: resolve/restore throw; a FAILED_READ diagnostic of the root AGENT.md gives RequestError.unreadableSessionAgent(file:reason:) (internalError, data.code AGENT_FILE_UNREADABLE, path, reason).
    - ProcessSchedules.make takes conflictVersions; RoutedACPAgent passes agentConflictVersions. Before, the scheduler registry always used FileVersionConflictSource (a real presenter per agent, also in tests).
    What did not work: a registry-level test that waited for the late registry's stream to end hangs: the CatalogRegistryFixture context may start no watch, so no stream ends. Replaced with an event-based unit test of afterLateResult. A 20000-iteration stand-alone race of FirstResult (give vs cancel vs value) resumed every waiter.
    Found: FailedSessionCompositionTests waited for liveChangeStreams == 0; with the scheduler on the agent's source, one stream is live until agent end. The helper now counts from the value before the composition.
    Pre-existing (seen in the red run with base product code): tests that use AgentClientHarness.makeInitializedAgent and open a session record "The test left 1 folders watched ... -user" (HarnessCleanup leak check of ^6bxzhhx on watcher/one).
  timestamp: 2026-12-10T17:14:10.384451+00:00
- actor: claude-code
  id: 01m9gg5de38cv9cm82k69xrg91
  text: |-
    ### implement — changed
    - evidence: commit 6e874d8c on lane/read-ends (pushed). Files: Sources Agent/BlockingFileReads.swift, Agent/SessionAgentResolution.swift, Agent/SessionAgentComposition.swift, Agent/SessionSetup.swift, RoutedACPAgent.swift, Schedules/ProcessSchedules.swift, Tools/AgentsComposition.swift; Tests BlockingFileReadCancelTests.swift (new), SessionAgentRegistryLifetimeTests.swift (new), Support/ReadGate.swift (new), Support/ItemHoldingPresenter.swift (new), Support/ProbingConflictVersionSource.swift, FailedSessionCompositionTests.swift, BlockingFileReadsTests.swift, Schedules/ProcessSchedulesTests.swift, TestSupport/Harness.swift.
    - run: /tmp/sah-build-remote swift test --filter 'BlockingFileReadCancelTests|SessionAgentRegistryLifetimeTests|BlockingFileReadsTests|ProcessSchedulesTests|StartedSessionPartsTests|FailedSessionCompositionTests|SessionAgentTests|SessionAgentResolution|SessionSetup' -> exit 1, "85 tests in 9 suites failed after 8.556 seconds with 42 issues". All 42 issues are the HarnessCleanup leak check ("The test left N folders watched"); no behavior failure, no hang. Base origin/watcher/one with --filter 'SessionSetup|SessionAgentTests' -> "54 tests in 3 suites failed ... with 35 issues", all 35 the same leak check: pre-existing (^6bxzhhx work).
    - registry count: 3 sessions on one folder -> live streams +3, all 3 end at close, count back to the start: sessions do not leak registries. Our leak was the scheduler registry (fixed).
    - open: Agents must give a cancel path for the coordinated read (rootAgent, load/build/reload) and for AgentReloadLoop.stop on the shutdown path; GatedStubModel StubChunkGate listed, not changed.
    - next: review; the leak check failures belong to ^6bxzhhx.
  timestamp: 2026-12-10T17:31:37.283393+00:00
- actor: claude-code
  id: 01m9gg8w7jjm59d6zwdwkpm3sw
  text: |-
    TestudoApp request (from the lead) written, not yet run (the lead said: wait for the review, then one run):
    - The form of the coded errors of this agent: a standard JSON-RPC code for the kind, the text for the person as the message, data.code with the name, other facts in data (TRASHED_SESSION, LIVE_SESSION, UNREADABLE_SESSION, MOVE_CONFLICT, DUPLICATE_SESSION). The SAH block -32090..-32099 of FoundationModelsACP is only for _sah/* methods and its table lives in that package, so it is not used.
    - The private SessionTrash helper codedDeletionError is now the shared RequestError.codedInternalError(_:message:data:) (Agent/CodedRequestError.swift). The deletion errors and AGENT_FILE_UNREADABLE both use it. No new form.
    - RequestError.unreadableSessionAgent(file:in:reason:): internal error, data.code AGENT_FILE_UNREADABLE, data.message (also the message) names the file relative to the working directory, for example "AGENT.md", with no full path and no content; data.path the full path; data.reason the cause.
    - Tests: kind == internalError, data.code, data.message has the file name and no "/", plus the session open test.
  timestamp: 2026-12-10T17:33:30.738956+00:00
- actor: claude-code
  id: 01m9gk890jap7mnbk2y6mkzvn1
  text: |-
    Agents main 749c3b1:
    (1) `load`, `reload` and `build` end on the caller's cancel with CancellationError: the coordinated read is cancelled, and its result is dropped. For a root agent, use the NEW `AgentRegistry.loadRootAgent(in:id:)` (async, cancellable) in place of the sync `rootAgent(in:id:)`. `stopWatching` ends on cancel. A reload cancelled during its build swaps nothing in.
    (2) Presenters do NOT leak in Agents (3 registries on one root: 0 → 3 → 0). So the ~92 live reload loops in the dump are registries that are never stopped or released. Lane U showed that our sessions do not leak them (3 → 0) and fixed the scheduler. Check the rest in the joined set: every agent's and session's registry gets `stopWatching()` and is released at its end (W2's harness check covers the test side).
    FOLLOW-UP after the pin lane (Agents ≥ 749c3b1 needs the new Extras): SessionAgentResolution moves to `loadRootAgent(in:id:)`, so that the read itself is cancelled and not only dropped.
  timestamp: 2026-12-10T18:25:36.786608+00:00
- actor: claude-code
  id: 01m9gt181ya208310v9pc7atn5
  text: |-
    Review of port/read-ends 70c925f3: FIX FIRST. Items 1, 2, 3 and 6 are fixed on port/read-ends. Not done now, by the lead's order:
    - Finding 4 (a resume falls back when a recorded catalog agent cannot be read): own card ^ex3dcwd.
    - Finding 5 (main's Agents pin can still hang a cancelled open through stopWatching): ends with the Agents pin move.
  timestamp: 2026-12-10T20:24:06.462887+00:00
- actor: claude-code
  id: 01m9gthgk2tv66y38nqk6yg19h
  text: |-
    ### implement — changed
    - evidence: port/read-ends ed2858e1 (pushed), on origin/main ff2295dd. `/tmp/sah-build-remote swift test --filter 'BlockingFileReadCancelTests|SessionAgentRegistryLifetimeTests|BlockingFileReadsTests|ProcessSchedulesTests|StartedSessionPartsTests|FailedSessionCompositionTests|SessionAgentTests|SessionAgentResolution|SessionSetup'` -> "Test run with 90 tests in 10 suites passed after 23.536 seconds", 0 leak reports, 0 other issues.
    - review items 1, 2, 3, 6 fixed. Item 4 is card ^ex3dcwd; item 5 ends with the Agents pin move.
    - note: aCancelledRegistryLoadStopsTheLateRegistry waits for the end of the stream. With the afterLateResult line deleted it waits with no end (it cannot pass); it does not give a failed expectation. This was not run with the line deleted.
    - next: review, then the lead merges to main.
  timestamp: 2026-12-10T20:32:59.490660+00:00
- actor: claude-code
  id: 01m9gtj5enmawe2d1r762wynt8
  text: 'MERGED to main ed2858e1 (fast-forward): a session open ends on cancel; an unreadable AGENT.md (failed read, no permission, not UTF-8, iCloud placeholder) gives AGENT_FILE_UNREADABLE on new and resume. Reviewed; run: 90 tests in 10 suites passed, 0 leaks. Open: Agents'' cancel of the coordinated read (loadRootAgent, pin move) and finding 4 (^ex3dcwd).'
  timestamp: 2026-12-10T20:33:20.853549+00:00
- actor: wballard
  id: 01m9n25ctsa73vk4ewqnndyh81
  text: A session open ends on cancel; an unreadable AGENT.md gives AGENT_FILE_UNREADABLE; the root agent read uses the cancellable loadRootAgent. Commits ed2858e1 and 9387528a; tests BlockingFileReadCancelTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:08.761104+00:00
position_column: done
position_ordinal: ffffffffdc80
title: 'A session open never hangs on a coordinated file read: the read ends on cancel, and newSession answers'
---
FoundationModelsACP read TestudoApp's hang dump (/tmp/sah-shared/testudoapp-dump-83034.txt, m3u1, load about 57; search `BlockingFileReads.read`). OUR newSession handler never answers:
- 14 tasks wait in `BlockingFileReads.read` (Agent/BlockingFileReads.swift): `withCheckedContinuation { queue.async { continuation.resume(returning: read()) } }`, with NO cancel path;
- the chain is ← SessionAgentResolution.workingDirectoryAgent(in:id:readRootAgent:) ← resolveUnselected ← RoutedACPAgent.resolveSessionAgent ← createSession ← newSession;
- 10 of the 14 tasks are flagged cancelled but cannot end;
- the client's `Connection.request` therefore waits for ever. ACP itself resumes correctly on close and on cancel.
Example task ids: 395370 (cancelled), 404235.
The read is a COORDINATED read (`NSFileCoordinator`) of the root `AGENT.md`. It waits until each file presenter and sync engine with a claim on the item lets it go. A presenter in the same process whose queue is blocked (for example one on the main actor while a test or the app waits), or a presenter that never answers, makes it wait for ever. The doc comment of `BlockingFileReads` accepts that "a read on the queue does not see the cancel of the task": that is the fault.
Work:
1. Find WHICH claim blocks, by reading: the presenters in this repository and in the app (TestudoApp's document or folder presenters), and on what queue each one runs. Report it.
2. A read ends on cancel: keep the `NSFileCoordinator` instance; on the task's cancel (`withTaskCancellationHandler`), call `coordinator.cancel()`. The coordinated read then gives an error, and the waiting task gets a cancel error, at once. The same for `withReadExecutor` (the agent registry load): its reads in FoundationModelsAgents need the same cancel. If that is Agents' code, ask Agents (foundationmodelsagents-8f) for a cancel path.
3. `newSession` answers the request on cancel with a cancel error, and never waits with no end.
4. The pool: the queue is concurrent with no width; a hang of many reads makes many threads. With (2) this ends, but note it.
5. Red tests with no clock: a file presenter that holds the item (a TestGate) makes the read wait; a cancel of the waiting task ends the read and the session open with a cancel error; a release of the gate lets a second open finish.
#bug
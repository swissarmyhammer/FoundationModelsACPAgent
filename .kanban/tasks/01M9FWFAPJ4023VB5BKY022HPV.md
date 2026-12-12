---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fwftgjhm00tpg3eypp4fmh
  text: 'FolderWatch lane on branch `route-index` (card rbbxv9z, additive): a path-prefix index of routes (an event is copied only into routes that hold it), watch/unwatch not behind a routing pass, a stated bound, and a PUBLIC live route count (for our route-count tests); its test: 5000 routes, routes visited per event. Main id follows from folderwatch-5a.'
  timestamp: 2026-12-10T11:47:46.834487+00:00
- actor: claude-code
  id: 01m9fyd3nagrh9ptq9c44rd63p
  text: 'Leaking owners (lane W, 2026-12-10): session close/fork/resume/trash leave no route; the leaks are agent-level: DotfolderRootWatch (Configuration/DotfolderRootWatch.swift) has no deinit and its reader task holds the stack watch, so each root watch of SettingsStore, ProfileStore (synced/profiles) and LibraryWatches (<user>, <home>/synced) whose owner is released without a stop stays on the shared watcher for the life of the process (the 456 leak reports of J-full1.log); the agent''s shutdown also did not stop the models profile watch or the library watches. Fix written on lane/watch-leak (not yet run): the root watch holds the stack watch; release/cancel stop it at once; shutdown stops the profile and library watches. Multitool pinned 2f3c1583 there.'
  timestamp: 2026-12-10T12:21:15.050240+00:00
- actor: claude-code
  id: 01m9g1fn0fe5sb01f64q0yrpnf
  text: 'Lane M (lane/doctor-rows, from watcher/one): 129 tests in 24 suites, 4 issues, none in its own tests: (1) ClusterAddressLockoutTests.theDoctorShowsTheChangedCluster: the changed-cluster WARNING is missing in ConfigurationDoctor''s output + 1 folder left watched — this is hotfix 3b''s test on the joined set (watcher/one merged main b1f2493c as aa521338): CHECK in the joined full run whether the merge lost 3b''s doctor path (not only a leak); (2) ScheduledAgentEndToEndTests.theResultOfTheFiringIsTheAnswerOfItsSession and theSessionOfTheFiringIsInTheSessionList: "The test left 1 folders watched" (the leak).'
  timestamp: 2026-12-10T13:15:04.079571+00:00
- actor: claude-code
  id: 01m9g2e8m07wxjet1g07fnmmw6
  text: 'ROOT CAUSE of the stall (lane W, by reading): Tests/FoundationModelsACPAgentTestSupport/HarnessCleanup.swift `HarnessRegistry.add(_:)` appends `harness.agent` to `agentsOfTheTest` (c870de0b, ^6bxzhhx) STRONGLY and `remove(_:)` never removes it, so every harness agent lives until the trait''s removeAll() after the test. (a) AgentReleaseTests wait inside the test for the agent''s release (no time limit): it never comes; in J-full1 all 4 started and never ended, each holding a HarnessTestGate slot forever → slots drain → 2082 tasks in SlotQueue.acquire. (b) The end-of-test leak check runs while the strong ref still holds each agent → the 139 reports (agent-level user settings level started by ModelsGraphChangeFeed.init `store.startWatching(cwd: nil)`, profile store, user library domains, process rule book; follower `.coding` levels). (c) Before W''s DotfolderRootWatch deinit fix, released agents never stopped those root watches either. FIX (approved; test support): weak refs in agentsOfTheTest; the trait shuts down each harness agent at test end (the product''s close path) before the leak check; plus a route-count proof: after an agent''s shutdown the shared watcher has its routes from before the agent started.'
  timestamp: 2026-12-10T13:31:47.200903+00:00
- actor: claude-code
  id: 01m9g2q254wma8v9gnptv4r69j
  text: 'FolderWatch main fca2e52: route index (5000 routes × 500 events: route checks 2,500,000 → 500); batches made outside the router lock (watch(folders:) and EventIDReads no longer wait behind routing); public `FolderWatcher.liveRouteCount`; descriptor measurement passed (2 open per cycle, bound 12). Lane W pins it and uses liveRouteCount for the route proof. stop() follows on main after the rebuild-replay fix.'
  timestamp: 2026-12-10T13:36:35.492587+00:00
- actor: claude-code
  id: 01m9g3c00j2de2y1nk85hr180y
  text: 'Lane W approved run (weak registry + each harness agent shut down at test end; FolderWatch fca2e52, Multitool 2f3c1583): 153 tests / 16 suites, 212 s tests, 441 s wall; the 4 AgentReleaseTests now END (they hung forever before). Remaining leak reports ~140: after agent.shutdown() exactly ONE folder stays — the user configuration layer root — held by Marketplaces'' `MarketplacesGraph.factsWatch` (MarketplaceFactsWatch.swift), which stops only in deinit and has no public stop; our MarketplaceStoreTable makes the endpoints and closed session entries keep them. Asked foundationmodelsmarketplaces-41 for `MarketplacesGraph.stopWatching() async`; then MarketplaceStoreTable.stop()/release call it.'
  timestamp: 2026-12-10T13:48:01.426731+00:00
- actor: claude-code
  id: 01m9g3pw0k7ej27nspw8chfs5e
  text: 'Marketplaces main e9301d5: `MarketplacesGraph.stopWatching() async` (cancels the facts watch reader, awaits the stack watch stop, then the reader''s end; idempotent; no-op with no facts watch; full run 927+339, reviewed). Lane W pins it and calls it from MarketplaceStoreTable.stop()/release(_:).'
  timestamp: 2026-12-10T13:53:57.779179+00:00
- actor: claude-code
  id: 01m9g4dztfsqb7m4tr92kfsmjx
  text: 'Lane W pushed lane/watch-leak 78915a3f: THE STALL IS FIXED (heavy suites end in 2–5 min of tests). Causes: (1) HarnessRegistry held agents strongly (AgentReleaseTests waited forever, slots drained); (2) DotfolderRootWatch had no deinit; (3) shutdown did not stop the models profile watch, library watches, marketplaces facts watch (now Marketplaces e9301d5 stopWatching). Final filtered run: 153 tests, 138 issues, 126 leak reports (base 139). STILL RED: (a) the per-test leak check blames other tests (folders registered from tasks another test started) → make attribution exact; (b) fork/child-run `<cwd>/.coding` still watched right after close (likely an unawaited release); (c) the exit test (liveRouteCount) exits 1 with no output; (d) RuleRegistry has no stop (asked Rules). Pins in W: Multitool 2f3c1583, FolderWatch fca2e52, Marketplaces e9301d5.'
  timestamp: 2026-12-10T14:06:35.343657+00:00
- actor: claude-code
  id: 01m9g5dn3n97e4ybz9bs54t0bb
  text: 'Rules card h73ng5c (in work): `RuleRegistry.stopWatching() async` returns when the service watches no folder of the registry and a reload in progress ended; after it no change gives a reload or onReload; a second call waits for the same stop; a load after it starts no watch; catalog()/reload() stay usable. Main id follows; then the agent''s shutdown calls it for the process rule book''s registry (in the ProcessWatchStops order).'
  timestamp: 2026-12-10T14:23:52.949595+00:00
- actor: claude-code
  id: 01m9g5x5erhp12d4rtjymjv7br
  text: 'Rules main fedfd2b: RuleRegistry.stopWatching() async (and RuleBook.stopWatching waits for its reload); 642 tests, review clean. It NEEDS Extras >= 7589cd8 (working-directory break), which the joined set is not on. So it is NOT pinned in lane W: it goes in the first step after the joined set merges (card kkq0vwz: Extras 7589cd8 + Router f67477db + our working-directory sites), and that commit calls registry.stopWatching() at the agent''s shutdown.'
  timestamp: 2026-12-10T14:32:21.208411+00:00
- actor: claude-code
  id: 01m9g6zx1fxje72fvyr5d19ahr
  text: 'Lane W ac4ac116 (strong registry + letGo + follow order): 152 tests / 103 s, 69 issues; 65 leak reports (56 `<user>`, 7 inbox, 2 `<home>/synced`); the heavy suites PASS. Fork/resume `<cwd>/.coding` holder: not the settings level and not the marketplace leases (counts 0). Next: the wrapper over HostFolderWatcher.shared takes a REQUIRED `owner` for each watch; the leak report prints the owner, so the holders are named with no trace.'
  timestamp: 2026-12-10T14:51:19.471549+00:00
- actor: claude-code
  id: 01m9g7d5ewydvdprk3erp1kd5r
  text: 'RULE for the joined set''s release to the app (coordinator, 2026-12-10): `main` keeps hotfix 3b''s CLUSTER binding. The app must NOT pin a `main` with the cluster binding until a person has a way to repair a changed cluster address. TestudoApp has that way prepared as a branch: a notice with one action that shows the hosts and records them through a person''s write. When the joined set is ready for the app, that branch goes with the same pin move, unless the user has chosen another way by then. Until then, the app is on `security-hotfix` with lane X''s interim: MCP servers and web keys are bound, and the cluster is not bound.'
  timestamp: 2026-12-10T14:58:34.076295+00:00
- actor: claude-code
  id: 01m9g8et7kq4a97zp7hsct7974
  text: 'Router card japbf5y: `RoutedSession.close()` called from outside AWAITS the end of an inbox watch, even one still in its start: `SessionInboxWatch.end()` cancels the watch and awaits its task. No FolderWatch change is needed. `unregister` stays sync and first. A close from the session''s own work returns at once, and its detached work awaits the end. Cost: a close in a slow start waits for that start (up to 6 s under load). Pin the Router main id when it comes. Note: the Router step needs Router >= f67477db (working-directory), so it lands in the post-joined-set step, unless the joined set moves to the working-directory pins first.'
  timestamp: 2026-12-10T15:16:56.691559+00:00
- actor: claude-code
  id: 01m9ga1010sr59rpt5g7ghxyzq
  text: |-
    ### review — findings
    - evidence: `review sha origin/watcher/one..675a203b` (root = laneW worktree): 9 confirmed, 11 refuted; plus 6 items from the coordinator's six checks. Engine: LibraryContentCatalog.swift:418, :428; ProfileStore.swift:739; SettingsStore.swift:613; HarnessCleanup.swift:338, :342; StubProfileFixtures.swift:162 (x2); SharedWatcherRouteTests.swift:176. Checks: SessionBuild.swift:287 (sibling close during the follow releases the library folder); ConnectionCloseTests.swift:91 (the registry holds the agent whose release it waits for); HostFolderWatcher.swift:71 (a second normalization, not canonicalPath); LibraryContentCatalog.swift:357 + SessionLifecycle.swift:517 (standardized keys vs canonical); SettingsStore.swift:635 (key read from the file system at follow and at release); SubagentAnnouncement.swift:225 + SessionResumeNested.swift:76 (a refused nested session is not closed).
    - next: lane W fixes each item on lane/watch-leak; then re-review.
  timestamp: 2026-12-10T15:44:21.024469+00:00
- actor: claude-code
  id: 01m9gcbhxpb41sbcxcjj7pjgbq
  text: 'Router main f7e501bd (^japbf5y, merged): after `RoutedSession.close()` returns, the inbox folder is not watched, even when the close came during the FolderWatch start. A move to the Trash waits too. Full run: 4139 + 74 + 19 tests. No API change. The pin lane takes Router ≥ f7e501bd; then the last 5 leak reports (nested inboxes) must be gone.'
  timestamp: 2026-12-10T16:25:04.182066+00:00
- actor: claude-code
  id: 01m9ggxzj9txa7b798rx3vfgnz
  text: |-
    Lane W2 (lane/watch-leak, from b93d8a50), findings so far:
    - Item 1 probe (temporary weak-probe test, not committed): after close + agent shutdown, the graph of BOTH groups (kanban, agents) stays held even after the WHOLE entry leaves the table; the Router session, the command registry, the projector, the tools, the staging and the agents tool/runner all go. So the holder is OUTSIDE the session table and outside the session objects. Next probe: does it go later (an unawaited task)?
    - Kanban views (coordinator ask): our session close did NOT close the KanbanGraph view. Now SessionOperationMount has `close`, the kanban factory gives `graph.close()`, and SessionSurface.shutdown awaits each mount close (and a failed composition closes the mounts it got). At our Kanban pin 9847ed15, KanbanGraph.close() only unregisters the view and ends its feeds: the board watch stops with no holder only from Kanban 96332d99 (^r5v2k7m). Last Kanban commit before the working-directory break edb0cdd0 is 986afa0c (candidate pin; not moved by W2).
    - Item 2 exit test: routes before 0, with a session 16, after the shutdown 2: `<process cwd>/.agents/rules` and `<home>/Rules` — the process rule book (Rules RuleRegistry has no stop at our pin; Rules fedfd2b stopWatching needs Extras >= 7589cd8, card kkq0vwz). Not ours to fix at this pin.
    - Item 3: the reproduction (held prompt, `shutdown()` cancelled at once, second shutdown, check of the watched folders of the test) PASSES on this branch: no cut point here. Lane T's branch is at 40116086, without lane W's commits.
    - Item 4: a parent closed between the parent check and the registration did NOT refuse the run's session (linkNested refused only a missing parent); the child registered under a closed parent. Fix: linkNested refuses a closed parent. Inbox checks of refused sessions: the trait still sees `<transcripts>/<id>/inbox` watched (Router late inbox stop; Router f7e501bd, in hand).
  timestamp: 2026-12-10T17:45:02.281603+00:00
- actor: claude-code
  id: 01m9gmnvpnwgqwy2wqwa1q4z35
  text: |-
    ### implement — stuck
    - evidence: fe470c9b pushed on lane/watch-leak (13 files). One filtered run: `/tmp/sah-build-remote swift test --filter 'SessionToolFactoryTests|SharedWatcherRouteTests|DotfolderRootWatchTests|OneProcessHostTests|AgentReleaseTests|ConnectionCloseTests|SettingsStoreTests|LibraryContent|SubagentAnnounce|SessionResumeNested|SessionSetupNestedTests'` -> "Test run with 181 tests in 18 suites failed after 14.373 seconds with 39 issues". Of the 39 issues, 35 are leak reports: Router inboxes `.coding/transcripts/<id>/inbox` (Router f7e501bd) and the Kanban folder/`.kanban` scan watches. 2 are the exit test (process rule book: `<cwd>/.agents/rules`, `<home>/Rules`; Rules fedfd2b is not pinned). 2 are aClosedSessionReleasesTheGraphOfAGroup (kanban, agents).
    - item 1 STUCK: the probes prove that the closed entry is NOT the holder. When the whole entry is removed, the graph of both groups still lives. The Router session, the command registry, the projector, the staging, the runner and the AgentRegistry are released. The announcer, runCallJoins, marketplaces and all surface endpoints stay alive, which is the AgentEnvironment set. All of them are released within one 50 ms sleep step but NOT within 100 Task.yield(). Not the cause: the late skills watch (waitForWatchStops before the removal changed nothing) and the terminal stream task (it ends within the yields). Next step: a heap trace (`leaks --traceTree`) or swift-inspect on the graph object at the read point, in a filtered run.
    - exit test (registry count): Agents has no public count of live registries or reload loops, at the pin or on main. API ask to Agents: `@_spi(Testing) public static var liveRegistryCount: Int` (or a count of live reload loops) on AgentRegistry.
    - review: `review sha b93d8a50..fe470c9b` with root = the laneW worktree ended with no response after 1800 s (MCP idle timeout). It did not run.
    - next: the coordinator decides on item 1 (heap trace) and on the pin moves: Kanban 96332d99+ (candidate 986afa0c), Router f7e501bd, and Rules fedfd2b.
  timestamp: 2026-12-10T18:50:30.485641+00:00
- actor: claude-code
  id: 01m9gpr7qxq084emvf02sbf9t4
  text: |-
    Lane H (lane/graph-holder, from lane/watch-leak fe470c9b): THE GRAPH HOLDER IS FOUND, and it is in FoundationModelsAgents, not in this package.
    - Method: a temporary probe put an ObjC associated object on the AgentsGraph and printed the stack of its release (KanbanGraph is an actor: it refuses associated objects). `swift-inspect` and `leaks --traceTree` came too late: the hold ends in the few ms before the tool suspends the process.
    - Release chain: Task completion -> closure context of `AgentCatalogNotices.init` (FoundationModelsAgents, Sources/FoundationModelsAgents/Tool/AgentCatalogNotices.swift, `following = Task { ... context.canStart ... }`) -> AgentsToolContext -> AgentRunner.deinit -> AgentEnvironment -> ToolCatalog.Kept (run tools) -> UnifiedGraphQLTool -> MultiTool.RegistryHolder -> ComposedGraphQLOwner -> AgentsGraph (and the kanban group).
    - Cause: the follow task captures the tool context (thus the runner and the environment) STRONGLY. `AgentCatalogNotices.deinit` only cancels the task and does not wait; the task ends later on the pool, and only then the runner and every graph go. Nothing in this package can await that task: it is private to Agents. Agents main 749c3b1 has the same code.
    - API ask to Agents: `AgentsTool.stopFollowing() async` (cancel the follow tasks of AgentCatalogNotices and AgentSearch and await their end), OR the follow task holds the context weakly. Then `SessionSurface.stopAgentRuns()` calls `await agents?.tool.stopFollowing()` and the test aClosedSessionReleasesTheGraphOfAGroup passes with one read.
    - Also: the closed entry keeps `agents` (AgentsMount: runner -> environment -> run tools -> registry -> graphs). While the agent keeps a closed entry, that mount holds the graphs; the test passes only because the agent goes at the end of its scope.
  timestamp: 2026-12-10T19:26:45.501207+00:00
- actor: claude-code
  id: 01m9gpyr46pkt6xjwysewrp3tf
  text: |-
    ### implement — stuck
    - evidence: 9172814f pushed on lane/graph-holder (14 files). One filtered local run: `--filter 'SessionToolFactoryTests|SubagentAnnounce|SharedWatcherRouteTests|SessionSetupNestedTests|SessionLevelFollowTests|DotfolderRootWatchTests|SessionResumeNestedRefusalTests'` -> "Test run with 136 tests in 13 suites failed after 12.147 seconds with 40 issues". Of the 40: 2 are aClosedSessionReleasesTheGraphOfAGroup (holder in Agents, see the comment before); 1 is theRefusedRestoredSessionKeepsNoWatchedInbox (Router inbox); the rest are leak reports, all `[package]`: `.coding/transcripts/<id>/inbox` (Router f7e501bd not pinned) and the Kanban folder / `.kanban` scan watches (Kanban 96332d99+ not pinned). No leak report names a watch of this package.
    - Coordinator items: NEW 1 fixed (isClosing before the first await; gate test RED then GREEN). NEW 2 fixed (closedCopy; test RED then GREEN; the `as AnyObject` box is the graph: the probe printed KanbanGraph and AgentsGraph). NEW 3 done. NEW 4 done (RefusedNestedSessionChecks). OLD 10: route test through the agent with a follow gate, passes. OLD 14: the test found a REAL defect (RED): FolderFollows.spelling used standardizedFileURL, which reads the file system (/private strip), so a removed folder never released; fixed, GREEN.
    - stuck: the graph holder fix needs the Agents API (`AgentsTool.stopFollowing() async`, or a weak context in the follow task of AgentCatalogNotices).
  timestamp: 2026-12-10T19:30:18.886034+00:00
- actor: claude-code
  id: 01m9gq2fzf9ehvh8y8wz92s4jy
  text: |-
    Lane H 9172814f (lane/graph-holder, on lane/watch-leak fe470c9b). HOLDER FOUND, in Agents: AgentCatalogNotices.init's `following = Task {…context.canStart…}` holds the tool context strongly (→ runner → environment → registry → graphs); its deinit only cancels. Asked Agents for `AgentsTool.stopFollowing() async`; then stopAgentRuns() awaits it. Fixed here:
    - NEW 1: `isClosing` is set before the first await, and linkNested refuses it (gate test);
    - NEW 2: `SessionSurface.closedCopy()` drops the endpoints, mount closes, codeContext and staging;
    - NEW 3 and NEW 4: shared helpers;
    - OLD 10: a sibling-close route test;
    - OLD 14: a REAL bug: `FolderFollows.spelling` read the disk through standardizedFileURL, so a removed folder's watch stayed. It is now path-only, with a test.
    Run (local): 136 tests / 13 suites, 40 issues = 2 (Agents holder) + 38 Router inbox / Kanban folders (unpinned fixes: Router f7e501bd, Kanban ≥ 96332d99, both in lane/pins).
  timestamp: 2026-12-10T19:32:21.615161+00:00
- actor: claude-code
  id: 01m9gq31jdrbq65nb89mf2emjq
  text: 'MERGED: watcher/one fast-forwarded to 9172814f (lanes W2 and H). Open: (1) the Agents holder: Agents adds `AgentsTool.stopFollowing() async` (and a weak context in the follow tasks), together with `liveReloadLoopCount`; then stopAgentRuns() awaits it. (2) The Router inbox and Kanban folder leaks: the pin lane''s versions (Router f7e501bd, Kanban ≥ 96332d99); the pin lane''s next run checks it.'
  timestamp: 2026-12-10T19:32:39.629082+00:00
- actor: claude-code
  id: 01m9grma2tfmkaj58ns2hnt016
  text: |-
    ### finish iteration 1 — stuck
    - no step run: the test step cannot be green yet. (1) aClosedSessionReleasesTheGraphOfAGroup needs Agents `stopFollowing()` (not on Agents main 749c3b1). (2) The Router inbox and Kanban folder leak reports need the package versions of `lane/pins`.
    - next: land `lane/pins`, then the Agents pin, then test and review.
  timestamp: 2026-12-10T19:59:33.978819+00:00
- actor: claude-code
  id: 01m9gt0pfdcsqt7pgab47kq17b
  text: 'lane/pins merged into watcher/one (0840ebda). Filtered run: 593 tests in 80 suites, 2 issues, both `aClosedSessionReleasesTheGraphOfAGroup` (needs Agents `stopFollowing`). All leak reports are gone with the new pins and the test fixes. Only the Agents holder keeps this card open.'
  timestamp: 2026-12-10T20:23:48.461308+00:00
- actor: claude-code
  id: 01m9gt14gz3vf8vacc8dzmb93h
  text: 'Joined full run (coordinator, 2026-12-10): ONE exclusive run, after lane G''s head is out and with the follow-up pin of Rules `unknownFacts` (>= 9e64524) and Multitool''s unresolved-call fix (>= c78e0258, plus its MCP-hint and snapshot fixes if on main) in watcher/one, so that the run is of what merges. FolderWatch stays 9bef2c3a. Router measured a ~9.5 minute inbox batch on 9bef2c3a under load: in the run''s result, name a slow watcher-batch test as "late batch"; do not treat it as our hang.'
  timestamp: 2026-12-10T20:24:02.847807+00:00
- actor: claude-code
  id: 01m9gx1jvtka40d3e9y047ydc7
  text: |-
    ### implement — stuck
    - evidence: tree FoundationModelsACPAgent-watcher, branch watcher/one at 0840ebda plus 2 changed files, NOT committed. THE LAST OPEN ITEM (the Agents holder) IS DONE: `SessionSurface.stopAgentRuns()` now awaits `agents?.tool.stopFollowing()` (Tools/ToolCatalog.swift). Pin: only Agents moved, 3e35244dfb747ae8cada3ba83f8f0f4aac10af59 -> d78f7f0ad49bf51d9c536eb716ff437a218e8633 (head of Agents main), in Package.resolved of the tree. No other pin moved. No golden file and no version expectation needed a change.
    - run Y1 (local, `--filter 'SessionToolFactoryTests|SharedWatcherRouteTests|SessionSetupNestedTests|Agents|AgentGroups|CatalogGroup'`): 116 tests in 30 suites, 4 issues: 2 = aClosedSessionReleasesTheGraphOfAGroup (kanban, agents), 2 = theCloseOfASessionEndsTheWatchesOfItsBoard.
    - aClosedSessionReleasesTheGraphOfAGroup: stopFollowing alone was not enough. HarnessRegistry holds each agent strongly to the end of the test, the agent keeps the closed entry, and closedCopy() keeps the `agents` mount, whose run tools hold the graphs. The test now hands its agent back (`HarnessRegistry.letGo(of:)`) after the shutdown. Run Y2 (that test only, a second run after this change): 2 cases passed, one read, no sleep.
    - NOTE for the product: while the agent lives, the closed entry still holds the graphs through its `agents` mount. ^1xa46ze (a closed root session leaves no entry in the table) removes that.
    - stuck: theCloseOfASessionEndsTheWatchesOfItsBoard failed in Y1 (`<folder>/.kanban` watched after the close). From reading Kanban ce93858, not proven by a run: KanbanGraph.close() returns before the release when a change round of the view runs, and gives no public wait. New card ^h3netq2 with the API ask. It was not run again.
    - next: the coordinator decides on ^h3netq2 (ask Kanban for the wait). The review findings boxes in the description are still unchecked.
  timestamp: 2026-12-10T21:16:43.258538+00:00
- actor: claude-code
  id: 01m9gx2n3kvp7485r8p2x6xr4p
  text: |-
    ### finish iteration 2 — stuck
    - implement: changed — aClosedSessionReleasesTheGraphOfAGroup passes with Agents d78f7f0 + stopFollowing()
    - test: red — theCloseOfASessionEndsTheWatchesOfItsBoard (intermittent: KanbanGraph.close may return before the board is released, ^h3netq2; asked Kanban)
    - commit: watcher/one aa74eeea (pushed); Agents pin d78f7f0 in Package.resolved.pins
    - review: not run
    - next: Kanban's awaited close; the 15 review boxes (fixed by lanes W2/H, not ticked); the closed entry that still holds graphs is ^1xa46ze.
  timestamp: 2026-12-10T21:17:18.323984+00:00
- actor: claude-code
  id: 01m9gy7p4732qjdhsp6168y52c
  text: 'Agents main 4d39104 has `@_spi(Testing) AgentRegistry.liveReloadLoopCount` (counted from the first load/reload; leaves at stopWatching or release; process-wide, so compare with the value before the agent starts, in an exit test). Follow-up: add it to the process-wide exit test (OneProcessHost / HostProcessEnd exit test): after the agent''s shutdown the count equals the value before the agent started.'
  timestamp: 2026-12-10T21:37:31.783427+00:00
- actor: claude-code
  id: 01m9gyr28v5j2jpzb81w81xa97
  text: 'watcher/one is 44cfc312: lane/secret-redact (cf17d192) and lane/process-end (1c918c45) merged; a call replaced as a whole by the redaction is always refused (^s8gz3tc). Pins: Router 112a1772 added (Package.resolved.pins updated). Before the joined full run: (1) base failures of ^tct4078 that remain (ModelsGraphTests profiles.store leaks and disk-change cases; RulesEndpointTests package leaks); (2) the follow-up pin: Rules with unknownFacts and the newest Multitool, with the fail-closed fix (^jnmg5gs) and the facts items (^1rs9t06) on this branch; (3) Kanban''s awaited close (^h3netq2).'
  timestamp: 2026-12-10T21:46:28.507782+00:00
- actor: claude-code
  id: 01m9gyvwwc3nmtf2z8fwk9bkrc
  text: 'Kanban main c74deeeb (2161 tests): scan places, path-ref folders and unloadable boards stop their watches when no view uses them; a dropped view releases too; a cancelled KanbanHost.close() returns and logs what still runs. NOT in it: ^h3netq2 (view.close() returns before the release while an operation runs) — Kanban''s next card. Take c74deeeb or newer in the follow-up pin of watcher/one.'
  timestamp: 2026-12-10T21:48:34.060337+00:00
- actor: wballard
  id: 01m9n25v9yryyssbf89m38hc2a
  text: Each watch of a session or agent ends at close; route-count tests cover it. Commits 78915a3f and fe470c9b. A closed entry that still holds graphs is card 1xa46ze. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:23.582551+00:00
position_column: done
position_ordinal: ffffffffe280
title: 'Watches leak on the one shared watcher: the joined set''s full run stalls'
---
2026-12-10: the full run of watcher/one stalled (~16 min, no progress; ended). swift-inspect: 2082 tasks wait for a harness slot; slot holders in ~1248 FolderWatcher.watch(folders:) / ~1180 DotfolderStacking.watch waits; the one busy core is FolderWatch's Route.delivery filtering FolderEvents. Cause: with ONE process-wide HostFolderWatcher.shared, the watches of closed test agents/sessions never end, so routes accumulate and each FSEvent batch is routed over all of them. The same leak hurts a long-lived app with many sessions. DECISION (coordinator): fix the LEAK in the product — every WatchedFolder and dotfolder watch a session or agent holds ends at its close — with route-count tests (sessions, child run, fork, resume, trashed session, agent shutdown); NO per-fixture watcher in tests (one shared watcher, user decision). FolderWatch's routing cost (O(routes × events)) is asked of folderwatch-5a (index by path prefix). Lane W on lane/watch-leak. No merge of watcher/one until one full run ends normally. Evidence: scratchpad conc-77006.txt, sample-77006.txt.

## Review Findings (2026-12-10 09:35)

> Scope: `review sha origin/watcher/one..675a203b` with `root` = the lane W worktree (lane/watch-leak, head 675a203b) — reviewed the diffs only — lines this change added or modified. 16 file(s) reviewed, 0 not reviewed.

> Engine note: the tool rules `code-hygiene/disallowed-constructs-swift`, `function-length-swift`, `idioms-swift`, `magic-numbers-swift` and `missing-docs-swift` declined `Sources/FoundationModelsACPAgent/Configuration/DotfolderRootWatch.swift`, `Tests/FoundationModelsACPAgentTests/DotfolderRootWatchTests.swift` and `Tests/FoundationModelsACPAgentTests/SharedWatcherRouteTests.swift` ("found no file at ..."): those tool rules did not read these three files, even with `root` set.

- [ ] `Sources/FoundationModelsACPAgent/Catalog/LibraryContentCatalog.swift:418` `reuse/reuse` — `LibraryWatches.stopAll()` repeats the body of `release(folder:)`: take the state under the lock, cancel the settings tasks, and await `stop()` on each file watch. The only difference is that `stopAll` takes every entry while `release` filters by folder. This is a near-match that should have been generalized instead of copied. Factor the drain-cancel-stop sequence into one private helper that takes the already-selected files and tasks. Have `release(folder:)` and `stopAll()` each select their entries (filtered or all) and pass them to the helper.
- [ ] `Sources/FoundationModelsACPAgent/Catalog/LibraryContentCatalog.swift:428` `duplication/duplication` — The new `LibraryWatches.stopAll()` repeats the stop sequence already in `LibraryWatches.release(folder:)`: cancel each settings task, then await `stop()` on each file watch. The two copies differ only in their source collection (all domains vs. one folder's domains). A later fix to the stop order or to a new watch kind would have to land in both copies. Extract a private helper such as `private static func end(files: [DotfolderRootWatch], tasks: [Task<Void, Never>]) async` that cancels the tasks and awaits each file watch's `stop()`. Call it from `stopAll()` (the changed code). The unmarked `release(folder:)` can call the same helper in a follow-up, since it is the pre-existing counterpart and changing it is separate work.
- [ ] `Sources/FoundationModelsACPAgent/Configuration/ProfileStore.swift:739` `reuse/reuse` — The loop that awaits `stop()` on each `DotfolderRootWatch` is written out again in place. The same loop appears in `SettingsStore.stopWatching()` and in `LibraryWatches.stopAll()`, so three stores each carry their own copy of the stop-all pattern for the same type. Add a static helper to `DotfolderRootWatch`, for example `static func stopAll(_ watches: some Sequence<DotfolderRootWatch>) async`, and call it from all three stores so the stop-all behavior lives in one place.
- [ ] `Sources/FoundationModelsACPAgent/Configuration/SettingsStore.swift:613` `code-hygiene/dead-code` — `heldLevels()` is an internal method with no caller. Its doc says only a test reads it, but nothing in the repository calls it, and the carve-out for test helpers needs a structural marker that this method lacks. Delete `heldLevels()`. Add it back with the test that uses it, or mark it with a suppression that states the reason.
- [ ] `Tests/FoundationModelsACPAgentTestSupport/HarnessCleanup.swift:338` `reuse/reuse` — `endAgents()` rebuilds the order-preserving, one-per-agent dedupe by hand (a local `Set<ObjectIdentifier>` with `insert(...).inserted`). `distinctAgentsOfTheTest()`, added in the same change at line 228, already performs that dedupe. The two copies can drift, and the second loop then re-derives the same set of already-ended agents. Extract the dedupe into one helper that takes the agent list, e.g. `static func distinct(_ agents: [RoutedACPAgent]) -> [RoutedACPAgent]`, and use it in both `distinctAgentsOfTheTest()` and `endAgents()`. Alternatively, have `endAgents()` shut down the distinct list of its reversed `agentsToEnd` and then the remaining distinct agents, so that only one dedupe is needed.
- [ ] `Tests/FoundationModelsACPAgentTestSupport/HarnessCleanup.swift:342` `duplication/duplication` — `endAgents()` runs two loops that do the same thing: each calls `await agent.shutdown()` and keeps a set of agents already shut down. The first loop is over `agentsToEnd`, the second over `distinctAgentsOfTheTest()` minus the ones already ended. The shutdown logic and the dedup logic are repeated, so a change to one loop (for example, how an agent is shut down or how dedup works) can drift from the other. Build one ordered list of agents to end: the `agentsToEnd` agents in reverse order, then `distinctAgentsOfTheTest()`. Deduplicate it once by `ObjectIdentifier`, then run a single `for agent in ... { await agent.shutdown() }` loop.
- [ ] `Tests/FoundationModelsACPAgentTestSupport/StubProfileFixtures.swift:162` `completeness/public-output-contract` — The fixture registers the agent for the end of the test with `HarnessRegistry.current?.endAfterTheTest(agent)`. Outside a test that has the `.closesHarnesses` trait, `current` is nil, so the call does nothing and the agent is never shut down. No issue is recorded, so a suite missing the trait passes silently and the watch leak this change is meant to catch goes unreported. The sibling helper `HarnessRegistry.endAfterTheCurrentTest(_:)` records an issue in exactly this case, and the new SharedWatcherRouteTests use that helper. The fixture should do the same. Replace the line with `HarnessRegistry.endAfterTheCurrentTest(agent)` so a missing trait is reported, as the other call sites already expect.
- [ ] `Tests/FoundationModelsACPAgentTestSupport/StubProfileFixtures.swift:162` `duplication/duplication` — `makeStubAgent` re-implements the body of `HarnessRegistry.endAfterTheCurrentTest(_:)` inline, as `HarnessRegistry.current?.endAfterTheTest(agent)`. The static helper does the same registration and also records an issue when no `.closesHarnesses` trait is present. This copy skips that check silently, so a fixture that runs outside the trait leaves its agent unended with no failure. The same registration is written in two places and the two versions already disagree. Replace line 162 with `HarnessRegistry.endAfterTheCurrentTest(agent)`, the same call used in SharedWatcherRouteTests.swift:56. That gives one registration path, and a fixture run without the trait fails loudly.
- [ ] `Tests/FoundationModelsACPAgentTests/SharedWatcherRouteTests.swift:176` `reuse/reuse` — `expectNoRouteAfterTheClose` writes its own directory-prefix filter over the watched folders. The prefix test is the same one `HarnessRegistry.leakedWatches()` already runs (`folder.standardizedFileURL.path + "/"` then `hasPrefix`). That logic now lives in two places, so a fix to how folder prefixes are matched (for example symlink or trailing-slash handling) would have to be made twice. Add a small helper to `HarnessRegistry`, such as `watchedFolders(under directory: URL) -> [URL]`, that holds the prefix comparison. Have `leakedWatches()` and `expectNoRouteAfterTheClose` both call it.

## Review Findings (2026-12-10 09:50) — the checks the coordinator asked for

> Scope: the same range, read against the six checks of the request. Held: (1) each new stop is awaited on its path (`DotfolderRootWatch.deinit` is a backstop, not the only stop); `SettingsStore.holds` returns false after `endWatching()`, so a later read keeps no state and starts no watch; `ModelsGraphChangeFeed.stop` awaits both start tasks before the stop. (3) `startWatching`/`levelState` are synchronous, and `release(cwd:)` and `stopWatching()` change `followers`/`levels` before their first await, so two releases, or a release and a follow, cannot make a follower count wrong. (4) `waitForTheEndOfTheWatches` has no clock and no sleep; `EventRouter.stateChanges()` yields the current states first, so an already-clean watcher does not hang it. The items below did not hold.

- [ ] `Sources/FoundationModelsACPAgent/Agent/SessionBuild.swift:287` (check 2) — the follow now runs before the entry, across an await (`followSessionLevel` → `settingsStore.startWatching`). A close of another session of the same folder in that window runs `releaseSessionLevel` (`SessionLifecycle.swift:515`): its `isStillOpen` reads only `sessions`, where the new session is not yet, so it calls `libraryWatches.release(folder:)`, which removes the folder from `openFolders` and stops its library watches. The new session then lands with its folder closed in `LibraryWatches`, so no folder domain of it is watched again until another open. The old order (entry first) did not have this. Count a follow in progress as an open of the folder (for example, keep an open count per folder in `LibraryWatches` that `open(folder:)` and `release(folder:)` pair), and add a route test with a sibling close during the install.
- [ ] `Tests/FoundationModelsACPAgentTests/ConnectionCloseTests.swift:91` (check 4) — the case waits for the release of its agent (`released.wait(for: "the agent is released")`), but the registry now holds that agent two ways: `AgentClientHarness` adds it to `agentsOfTheTest` (`Harness.swift:155`), and `makeStubAgent` (via `ScriptedPromptFixture.make`) adds it to `agentsToEnd` and `agentsOfTheTest` (`StubProfileFixtures.swift:162`). `dropClientEnd` (`ConnectionCloseTests.swift:183`) only calls `remove(harness.lifetime)`, whose doc there still says "the registry does not keep the agent". The release cannot come during the test. Hand the agent back with `letGo(of:)` as AgentReleaseTests does, and sweep every other test that waits for the release of an agent of a registered fixture.
- [ ] `Sources/FoundationModelsACPAgent/Agent/HostFolderWatcher.swift:71` (checks 4 and 5) — `HostWatchOwners.key(of:)` is a new path normalization (`standardizedFileURL.path` with the end slash dropped), not the existing `URL.canonicalPath` (`SessionAgentResolution.swift:340`). The watcher keys its states by the path as FSEvents gives it, so an owner recorded under one spelling (`/var/...`, `/tmp/...`) is not found for the folder that `leakedWatches()` reports, and `describe(_:)` names it `package`: the attribution is not exact. Key the table by `canonicalPath`.
- [ ] `Sources/FoundationModelsACPAgent/Catalog/LibraryContentCatalog.swift:357` and `Sources/FoundationModelsACPAgent/Agent/SessionLifecycle.swift:517` (check 5) — `LibraryWatches.key(of:)` and the `isStillOpen` test of `releaseSessionLevel` still key by `standardizedFileURL.path`, while `SettingsStore.followerKey` now keys by `canonicalPath`. A fork or resume that gives the other spelling of the folder releases the settings level but not the library folder (open under one key, release under the other), so the library watch of the folder stays: the same leak this change fixed in the settings store. Use `canonicalPath` for every folder key of the follow and the release.
- [ ] `Sources/FoundationModelsACPAgent/Configuration/SettingsStore.swift:635` (check 3) — `followerKey` reads the file system (`resolvingSymlinksInPath`) at the follow and again at the release. Foundation strips `/private` only when the result exists, so a folder that is gone at the release (a trashed session, a test directory removed before the close) gives `/private/var/...` at the release and `/var/...` at the follow: the release finds no follower, and the level state and its watch stay. Keep the key computed at the follow for the release (for example, the caller keeps it, or the store maps the given URL to its key), and add a test that removes the folder before the release.
- [ ] `Sources/FoundationModelsACPAgent/Agent/SubagentAnnouncement.swift:225` and `Sources/FoundationModelsACPAgent/Agent/SessionResumeNested.swift:76` (check 6) — both product callers of `registerNestedSession` catch the throw, log it, and do not close the session. The new doc (`SessionBuild.swift:382`) says the caller closes a refused session or its inbox watch stays on the one folder watcher. `ActiveSession.descendants` holds forks only, so no other path in this repository closes it. Close the session in each catch (`await session.close()`), as `SessionSetupNestedTests` now does.
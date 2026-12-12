---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9drt7qcsvnke4catmnwdh7y
  text: 'Extras'' list for the DOTFOLDER part of this window (branch `dotfolder-folderwatch`, head 94a2e71, moving its FolderWatch pin to a85c85a; new head to come). `DotfolderWatcher` is REMOVED (no alias). The host keeps `import FolderWatch` and makes ONE `DotfolderWatchService(folderWatcher: HostFolderWatcher.shared)`, and gives it to each consumer (Skills, Rules, Marketplaces with the user layer''s stack, Agents). Our own watches: `stack.watch(with: service) async -> DotfolderStackWatch`; read `watch.changes` (`DotfolderChange { layer, relativePaths, readsAll }`), `watch.states()`, `watch.stop()`. Tests: `import DotfolderWatchTestSupport`, `GivenDotfolderEvents()`. Our sites on main 63c8168a: Configuration/SettingsStore.swift:172 (doc), :283, :934; Configuration/ProfileStore.swift:478, :706; Catalog/LibraryContentCatalog.swift:331, :341, :343; Tools/AgentsComposition.swift:267 (doc); pass the service: Agent/AgentRules.swift:1, Tools/CatalogContext.swift:1 (and where we build Skills/Rules/Marketplaces/Agents); Tests/…/Support/AgentRegistryFixture.swift:5 (doc). Keep (FolderWatch direct, host): HostFolderWatcher.swift, FolderWatchDoctor.swift, RoutedACPAgent.swift, Benchmarks. WITH THIS: card dbhyex5 (no session-level watch kept; a follower''s `watch.stop()` at close) and card p6r30tk (Marketplaces gets the user stack + the service). Prepare on a branch; merge only in the window.'
  timestamp: 2026-12-09T16:05:04.876995+00:00
- actor: claude-code
  id: 01m9dtx2ptbzw82ta2wnt216dd
  text: 'Extras `dotfolder-folderwatch` head 90d46d2 (rebased on Extras main 9fcac02, FolderWatch pin a85c85a; full suite green; review clean). New test support: `GivenDotfolderEvents(holdingFirstStreamStart:)`, `waitForHeldFirstStreamStart()`, `releaseFirstStreamStart()`, `watchedFolderCount` (use `watchedFolderCount` for the dbhyex5 test: N sessions open and close → back to the base).'
  timestamp: 2026-12-09T16:41:35.194898+00:00
- actor: claude-code
  id: 01m9dv2evkd5w76xpda9397hh4
  text: 'Router branch `inbox-folderwatch`, head d61f23b0 (on Router main 85cebf4a; FolderWatch a85c85a): the required `folderWatcher:` in `Router.init` and `RouterSessionDirectory.init(limits:folderWatcher:)`. Prepare against it; merge only in the window.'
  timestamp: 2026-12-09T16:44:31.475430+00:00
- actor: claude-code
  id: 01m9dx32znj2gvpyqbzngtexmc
  text: 'Rules branch `dotfolder-watch` (head 2078190; merges in the window): (1) `RuleRegistryOptions(... folderWatcher: FolderWatcher?)` → `RuleRegistryOptions(... watchService: DotfolderWatchService?)`: give the host''s ONE DotfolderWatchService. (2) `RuleRegistry.load()` no longer throws FolderWatchError: when the watch cannot start, load() reads the user folders once, and `registry.catalog().diagnostics` has one FOLDER_WATCH_FAILED diagnostic per user folder (kind `.folderWatchFailed`, `url` = the folder), the same as a rule book. So REMOVE our fallback in AgentRules.loadRuleRegistry (the catch of FolderWatchError and the second registry with no watch); FolderWatchDoctor reads the registry catalog diagnostics in place of `FailedWatch.error` (with the books'' diagnostics, ae15rp3). Rule books: no API change. Test: a watch that cannot start gives the doctor one row per user folder and the rules still load.'
  timestamp: 2026-12-09T17:19:49.237273+00:00
- actor: claude-code
  id: 01m9dx5s7h1tg7mbqqmkts2te5
  text: 'Multitool branch `watcher-window` a42cc4fc (the window, not yet open): `withFiles(...)` needs `folderWatch: .watcher(<the one host FolderWatcher>)` or `.none`. Sites (at 70470b15; lines may have moved): Sources/…/Tools/ToolCatalog.swift:~752 and Tests/…/PromptContentTests.swift:~44; doc comments at ToolCatalog.swift:~697 and Configuration/ToolSectionCodec.swift:~92 name the old form. The Router sites as before (ComposedAgent.swift:~577, EchoModel.swift:~583, FitFallbackBudgetTests.swift:~85, IntegrationTests EmbeddingModelTests.swift:~57, Support/LiveAgent.swift:~54). Pass the SAME `HostFolderWatcher.shared` to both: the one FSEvents stream of the process.'
  timestamp: 2026-12-09T17:21:17.553728+00:00
- actor: claude-code
  id: 01m9dxsfrtcfsxd2xq2q4xex7s
  text: 'Extras `dotfolder-folderwatch` new head 1edcdbd: FolderWatch is now `branch: "main"` (0c0f2a0, holds a85c85a), because SwiftPM refused two FolderWatch requirements in the consumers. No API change. Our Package.swift also names FolderWatch: check that our requirement is `branch: main` too, so one FolderWatch resolves for the graph.'
  timestamp: 2026-12-09T17:32:03.226859+00:00
- actor: claude-code
  id: 01m9dyph0173bmxw6bandr8985
  text: 'Skills branch `lane/dotfolder-watch` f71ac07 (merges in the window with Extras `dotfolder-folderwatch`; 1111 tests): each `SkillsRegistry` init takes `watchService: DotfolderWatchService? = nil` in place of `folderWatcher: FolderWatcher?` (the host''s ONE service, the same to each package): `init(roots:mode:policy:watchService:templateContext:)`, `init(stack:...)`, `init(layers:...)`, `init(marketplaces:stack:...)`. `watchStates` is now `[DotfolderStack.Layer: DotfolderWatchState] { get async }` (was sync `[URL: FolderWatchState]`: our doctor/tests that read it change). `stopWatching()`, `reload()`, `stopMeasure`, `rebuildQueueMeasure` unchanged. To build early: Skills f71ac07, Extras 1edcdbd, FolderWatch 0c0f2a0.'
  timestamp: 2026-12-09T17:47:54.753617+00:00
- actor: claude-code
  id: 01m9dyvhp5zqw8m49vgd1936he
  text: 'Agents branch `prep/dotfolder-folderwatch` 25db5bb (the window): `AgentRegistry(..., watch: true)` → `AgentRegistry(..., watchService: service)`, the host''s ONE `DotfolderWatchService(folderWatcher:)` over the same FolderWatcher that the Router gets.'
  timestamp: 2026-12-09T17:50:39.301316+00:00
- actor: claude-code
  id: 01m9e0djscbfc32mgc826yyv78
  text: 'FolderWatch main 056040f (with 8a4459c; 142 tests) for our FolderWatchDoctor CHECK: `FolderWatcher.liveSystemWatcherCount: Int` (static: live watchers whose service reports `isSystemService == true`; steady state MUST be 1; a just-released watcher can live a moment in a queued job) and `SystemFolderEvents.liveStreamCount: Int` (static: FSEvents streams started and not ended, all watchers; ≤ 3 = running + one starting + one ending; an ended stream''s descriptors close a few ms after it leaves the count). A second system watcher logs a `.warning` naming the fix. NEW protocol requirement: `FolderEventService.isSystemService: Bool` (default false; SystemFolderEvents true): a service that WRAPS SystemFolderEvents must forward it (our test wrappers, e.g. a TimedFolderEvents, if any is kept). Doctor rows: an error when `liveSystemWatcherCount > 1` at steady state (read after the host is up, not during a release), and a row with `liveStreamCount`. Test with a second watcher made on purpose.'
  timestamp: 2026-12-09T18:17:58.828022+00:00
- actor: claude-code
  id: 01m9e34st4evz83hg2cxyeeatk
  text: 'Kanban main bc2cf0d2 (pins: Extras 96d8a91 step 4, Multitool 0d7d35bd, CodeContext 1d00151, registry e71698c; FolderWatch 3256d473, Router 89fdc87d; no Kanban API change). NEXT for this window: Kanban `break/one-watcher`: `KanbanHost.shared` GOES; `KanbanHost.init(watchingWith:)` takes the host''s one watcher; Kanban sends the migration lines when green.'
  timestamp: 2026-12-09T19:05:36.836781+00:00
- actor: claude-code
  id: 01m9e7cd6bmejwgnjh7bmct50e
  text: 'A FIFTH watcher: CodeContext `Index/Watcher.swift:795` `init(watcher: FolderWatcher = FSEventsFileEventSource.sharedWatcher)` (its own watcher). CodeContext makes the parameter REQUIRED and removes `sharedWatcher`; we pass `HostFolderWatcher.shared` (lines to come). The proof test (`liveSystemWatcherCount == 1`) runs in a session with EVERYTHING mounted (code context with its index watcher, kanban, files, the rules/skills/marketplaces/agents stacks), after each has started its watch (an awaited event), and also asserts `liveStreamCount ≤ 3`.'
  timestamp: 2026-12-09T20:19:40.363153+00:00
- actor: claude-code
  id: 01m9fv7whde05h4nbak60wrcgx
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — 17 commits ^qytf60q on origin/watcher/one: a3ec9db9 (Router), d022b199 (files), 3ed060c9 (one Kanban host), f537f269 (one DotfolderWatchService, HostDotfolderWatch.swift:14), 9244e41a (code index), and f6c816b1/7e0a7473 (the doctor checks FolderWatcher.liveSystemWatcherCount and SystemFolderEvents.liveStreamCount, FolderWatchDoctor.swift:83). Item 5, the status line, is TestudoApp''s side. None is on origin/main.'
  timestamp: 2026-12-10T11:25:58.189902+00:00
- actor: wballard
  id: 01m9n242nst5vt21ew7c10d5m1
  text: One host folder watcher serves the Router, files, Kanban, the dotfolder service and the code index; the doctor fails on more than one system watcher (OneProcessHostTests). On main through the watcher/one merge. Closed by the board sweep of 2026-12-12.
  timestamp: 2026-12-12T12:02:25.593618+00:00
position_column: done
position_ordinal: ffffffffd480
title: 'The watcher window: ONE FolderWatcher per process, passed to the Router, Multitool''s files, Kanban''s host, Extras'' dotfolder service and the status line'
---
The user's decision: ONE FolderWatcher per process. The Router found FOUR in one app process (our `HostFolderWatcher.shared`, AgentViewKit's status line default, Kanban's `KanbanHost.shared`, Multitool's `FilesGraph.processWatcher`). Each owner makes its watcher a REQUIRED value from the host, on a branch, for the coordinator's watcher window. IN THAT WINDOW we pass `HostFolderWatcher.shared` (the agent's one host watcher) to:
1. the Router: `Router.init(..., runClock:, folderWatcher:)` and `RouterSessionDirectory.init(limits:folderWatcher:)` (Router card ^kb6kf4d). Our call sites: ComposedAgent.swift:~581; Configuration/EchoModel.swift:~583; Tests/…/FitFallbackBudgetTests.swift:~85; IntegrationTests …/EmbeddingModelTests.swift:~57; …/Support/LiveAgent.swift:~54;
2. Multitool's files capability (`withFiles(folderWatcher:)`; no `FilesGraph.processWatcher` default);
3. Kanban's host (no `KanbanHost.shared` watcher of its own);
4. Extras' `DotfolderWatchService` (ONE service over the host watcher: SettingsStore, ProfileStore, LibraryContentCatalog, AgentsComposition move to `stack.watch(with:)`; card dbhyex5 with it);
5. through us, TestudoApp gives it to AgentViewKit's status line.
CHECK: our `FolderWatchDoctor` reads FolderWatch's count of live watchers (AgentViewKit adds it) and FAILS on more than one; a test. Tests pass one watcher per test process (a real one, or a fake from FolderWatchTestSupport). Needs FolderWatch ≥ a85c85a. Prepare on a branch; MERGE only in the window. #folderwatch #break
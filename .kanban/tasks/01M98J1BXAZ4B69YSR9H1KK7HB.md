---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m99dwjaq8cd1sb0dyaxmkvjw
  text: 'Waiting on Multitool (2026-12-07): (1) branch `search-no-score` (card 01M99DVPYYJ6H6BG244V2A7BGD) drops `SessionSearchMatch.score` and `ExternalSessionSearchResult.score`; full id comes at its push; lane F pins it. (2) The swift-sdk fix (each server request in its own Task; notifications/cancelled cancels it; disconnect cancels and waits for each handler) is on swift-sdk branch `client-request-tasks`, NOT landed (a reconnect race in work). Four MCP tests wait on it: ElicitationRelayTests.aRunCancelAfterAURLAcceptSendsOneCompletion, .aURLCompletionWhileTheRelayWaitsForRespondSendsOneCompletionAfterTheAccept, .aClientWithoutTheCapabilityIsHeadlessAndTheToolGetsCancel, SessionLifecycleTests.afterCloseNoSpawnedStdioServerProcessRemains (the last two may not fit the swift-sdk picture: run them alone after the pin). RULE after that fix: our MCP client request handlers (elicitation) must react to a cancel (withTaskCancellationHandler), else disconnect() blocks; never `await client.disconnect()` inside a handler. Check our elicitation handler for this at the pin.'
  timestamp: 2026-12-07T23:37:09.207045+00:00
- actor: claude-code
  id: 01m99nfaebc4z7ag6a3e6gbtje
  text: 'Pins for lane H (the move to the new Extras), 2026-12-07: Extras main (4e9adf4 or later, with PageList), registry 1d610fb (SearchQuery.listPage, SearchQueryError INVALID_QUERY), Skills b15b1ab, Rules 415effb, Multitool main 2ee54ad18d6cc5dcc6e70ba439b591468bbacd4a (Extras ac8e6e5, registry cd15bb2; it has the score removal 01a24f9d; a `sessions` tool answer can end with an `ignored: <key>` line). Kanban: NO main compiles against Extras main yet (TaskTimeline.swift:74 PageCursor without `list:`) — asked the coordinator. Lane H''s work is in `git stash` "lane H: profiles filter" and its pins in scratchpad Package.resolved.laneH. Merged on wip/step-3 (not pushed yet): lanes C, E, D, G with pins Extras 1446b55, Agents 689792f, Marketplaces 5a29beb, Router da6a96f0 (scratchpad Package.resolved.merge1).'
  timestamp: 2026-12-08T01:49:43.755495+00:00
- actor: claude-code
  id: 01m99sx8m0jyw6qg3q004pq0b9
  text: 'Lane H pin set, update (2026-12-07): Multitool main ad73f932a20a90cae526940de5c753ba7cac2024 (Extras ac8e6e5, registry cd15bb2, Router 70db1e65, swift-sdk 0286fc2): `list mcp servers` / `Query.mcpServers` take `filter`; a limit below 1 gives INVALID_PAGE_SIZE (was INVALID_MCP_SERVER), also on search mcp servers — check our tests that expect INVALID_MCP_SERVER for a bad limit at that move.'
  timestamp: 2026-12-08T03:07:14.944503+00:00
- actor: claude-code
  id: 01m99trbw5m969w89vvazdf8jc
  text: 'swift-sdk client fix LANDED (2026-12-07): fork main 071ef7662d4e5611ae39aa3b2455a71aa0aeb65c (each server request in its own task; notifications/cancelled cancels the handler, no response; disconnect cancels and waits for each handler). Ours is a8a0126cb6b7: move it in lane H''s pin set (with Multitool''s next main, which pins it). Then run alone: ElicitationRelayTests.aRunCancelAfterAURLAcceptSendsOneCompletion, .aURLCompletionWhileTheRelayWaitsForRespondSendsOneCompletionAfterTheAccept, .aClientWithoutTheCapabilityIsHeadlessAndTheToolGetsCancel, SessionLifecycleTests.afterCloseNoSpawnedStdioServerProcessRemains; and check that our elicitation handlers react to a cancel (withTaskCancellationHandler) and never call `await client.disconnect()` inside a handler.'
  timestamp: 2026-12-08T03:22:03.013630+00:00
- actor: claude-code
  id: 01m99y96c07e52yfddf1w74tex
  text: 'Lane H pin set, update (2026-12-07): Multitool main 9803d1eaa28b9cf6c2fbada581208e20345f0985 pins swift-sdk 071ef7662d4e5611ae39aa3b2455a71aa0aeb65c and makes its elicitation handler end on a cancel (server cancel or client disconnect ends the question through ToolContext.endElicitation; a disconnect no longer waits for the user). Its pins: Extras ac8e6e5, registry cd15bb2, Router 70db1e65. A host handler that ignores a cancel: the call ends without its answer and a later answer has no effect. Take Multitool 9803d1e + swift-sdk 071ef76 in lane H; then run the 4 MCP tests alone.'
  timestamp: 2026-12-08T04:23:40.160494+00:00
- actor: claude-code
  id: 01m9anrkr38t8zk2kwdszmcg5s
  text: 'Multitool lane F (shared argument names) goes to main soon; take it at the next Multitool pin move and check our tests: (1) `label`/`unlabel` are now aliases of `tag`/`untag` (tag session, untag session, tag/untag mcp server; GraphQL label, labelSession, unlabel, unlabelSession): a test that expects `label` to fail now fails. (2) `export session` is never inferred: a sessions call with no op and a path gets a corrective; give `op: "export session"`. (3) One order of the path names: path, file, filePath, filename, pathname, dir, directory, folder, dirpath, id, fileId, fileID; the first one wins. (4) The export path takes only file names (path, file, filePath, filename, pathname, fileName); `dir`/`folder`/`directory`/`dirpath` no longer set it. Also: an ambiguous name (for example `dir` in a shell call) gets the corrective "dir can mean path or workingDirectory; give one of them". Multitool sends the merge commit id.'
  timestamp: 2026-12-08T11:14:02.627506+00:00
- actor: claude-code
  id: 01m9apsj3t7vbakcqm4whnwv9h
  text: 'Pin moves after step 3 (2026-12-08): (1) FolderWatch main 3ffa341 in place of 6473c56 (no API change; a missing folder that appears with other letter case or through a later symbolic link now gets its proof and events). (2) Agents S7 removes the old per-session scheduler: `ScheduledAgentEndToEndTests` and each `AgentRunner.schedule*` call stop compiling at the next Agents pin move; move those tests to the schedules tool in that same lane. (3) Marketplaces adds `ProfileMarketplaceProgress.skipped(ids:)` (card akxw489). (4) Kanban gives `KanbanHost.purgedFiles(inFolder:)` for our doctor. (5) Extras K2 (each list has `filter`) waits for our main: tell the coordinator the commit id when step 3 with the profiles `filter` (lane H) is pushed.'
  timestamp: 2026-12-08T11:32:02.298874+00:00
- actor: claude-code
  id: 01m9aq02qzjs4yfq5xsfca5wf8
  text: 'USER DECISIONS (2026-12-08, via coordinator): GraphQL is the product surface; the standard operations are a standard of the ENDPOINT, not of the model tools. One unified GraphQL namespace for the host, grouped by catalog (for example `skills { list(filter:) show(id:) }`, `mutation { skills { trash(input:) } }`); Extras writes it in `docs/SHARED-SURFACES.md` (''The unified namespace''). HOLD: no new model-tool operation; no rename of a root field and no new golden for a rename until the coordinator says go. Stores, behaviour, error codes, pages, filters, tags, Trash behind the endpoint, tests, views, fixes and pin moves go on. Remove and revert nothing.'
  timestamp: 2026-12-08T11:35:35.935474+00:00
- actor: claude-code
  id: 01m9ax045k6fatmvzvvxjfjy78
  text: 'Multitool main 3485afdd (pins Extras 89eb784, registry a97bf90): removes `elicitEndingOnCancel`; no schema, golden or tool change. A bound-run question that ends on a cancel now gives its sink `RunPlane.taskCancelledReason`, not `handlerCancelledReason`. Our code names neither (grep 2026-12-08); the ElicitationRelayTests cancel cases may read the reason text: check them at the Multitool pin move (lane H).'
  timestamp: 2026-12-08T13:20:28.851173+00:00
- actor: claude-code
  id: 01m9babqjew80y59s7btw5asj9
  text: 'FolderWatch main 33b82eb (85 tests; no API change): a restart of the shared stream KEEPS the marker error of a folder that is not live (`stateChanges()` no longer flips failure → nil → failure; the log warning is not repeated). Batches unchanged. Take it at the next pin move; our FolderWatchDoctor rows can then read a steady failure.'
  timestamp: 2026-12-08T17:14:00.654108+00:00
- actor: claude-code
  id: 01m9bmp3hscb9aj0h5k3ykmsj6
  text: 'FolderWatch main 564c0b9 (no API change): the start cost is bounded: an absent folder is resolved once at its watch; pauses only probe; a start does no path work for other watchers; a burst of watches shares one first pass. It unblocked TestudoApp''s root run. Pin it at the next pin move (in place of 3ffa341 / 33b82eb).'
  timestamp: 2026-12-08T20:14:26.361197+00:00
- actor: claude-code
  id: 01m9bnp4nzdg8zqgv34c9zv15c
  text: 'Multitool (coming, not on main yet): `tools.files.glob` and the files endpoint''s `Query.glob` take `first`/`after` (default 10), give one page and `nextCursor`; `capped` goes; a call with no `first` gives the first 10 paths, not up to 10,000; `search files` pages past 10,000. OUR ONLY CALLER: `FilesVerbSupport.invokeGlob` (Tests/.../Support/FilesVerbSupport.swift:95, verb path `files.glob`), used by FilesExcludeTests :103 and :121 (a `*.jsonl` glob). At that Multitool pin: if the fixture can have more than 10 matches, follow `nextCursor` (or decode the page); also check the verb path name after the short-name rename.'
  timestamp: 2026-12-08T20:31:56.095457+00:00
- actor: claude-code
  id: 01m9bqbtm47kbm7vcn7fxk3km9
  text: 'From the Marketplaces helper (2026-12-08): a FRESH resolve of our main does not build: Router main changed `RoutedSession`, so `Tests/FoundationModelsACPAgentTests/Support/CloseCountingRoutedSession.swift:23` "does not conform to protocol ''RoutedSession''" (probably `replaceTools(_:)` of Router 32a832ea, ^6fqdevg). Our pinned resolve builds. At the next Router pin: add the new requirement to each test stub of `RoutedSession` (CloseCountingRoutedSession and any other), and the `.toolsChanged` arm.'
  timestamp: 2026-12-08T21:01:15.268055+00:00
- actor: claude-code
  id: 01m9br6e4ejq189wzhyv6jhv3t
  text: 'Multitool main d9c7725e: the glob page is IN: `tools.files.glob` / `Query.glob` take `first` (default 10) and `after`, give `nextCursor` and `total`; `capped` gone; no `first` → 10 paths; equal modification times in descending path order; a bad page → INVALID_PAGE_SIZE / INVALID_CURSOR. Also gone: the 1000-character pattern limit and the 10 MiB write limit. No Swift API break. At our Multitool pin ≥ d9c7725e: FilesExcludeTests (:103, :121, via `FilesVerbSupport.invokeGlob`) must follow `nextCursor` if its fixture can match >10 files, and decode the page form.'
  timestamp: 2026-12-08T21:15:47.214773+00:00
- actor: claude-code
  id: 01m9btp6555yjz1kgv3kb329fc
  text: 'Extras main 35e50ac (Needs Input types, released): BREAK at the next Extras pin past d3aa6fd: `SessionDirectoryEvent` has three new cases `elicitationOpened(PendingElicitation)`, `elicitationStateChanged(id:sessionId:state:)`, `elicitationClosed(id:sessionId:state:reason:)`. Our exhaustive switch at `Sources/FoundationModelsACPAgent/Search/TranscriptSearchUpdates.swift:272` stops compiling: add the cases (the transcript search ignores them). `SessionContentCatalog.swift:201` has a `default` (not affected). Lane K stays on d3aa6fd, so this goes to the next Extras pin.'
  timestamp: 2026-12-08T21:59:20.485315+00:00
- actor: claude-code
  id: 01m9bxqhyt52agb9tgxg074x2m
  text: 'FolderWatch main 3256d47: new `watch(folders: [URL])` = one stream rebuild for a list (all or nothing). FolderWatch already shared one rebuild among watches that arrive together (564c0b9); the slow setups came from Rules awaiting `watch(folder)` for each folder in turn. Rules (its card r72kyz1) calls `watch(folders:)` once per book and arms the watch in the background. Our own code has no loop of `FolderWatcher.watch` (checked: only `ExternalSessionIndex.swift:231` calls its own fileSystem `watch(folders, …)`, already a list). Pin FolderWatch 3256d47 with the Rules fix id; then measure the 19 suites again.'
  timestamp: 2026-12-08T22:52:31.066191+00:00
- actor: claude-code
  id: 01m9c48wwk6e45ge8npkt3sfv4
  text: 'The remaining `stopWatching()` wait (up to 49.8 s, 10 of 124 calls, on Skills 28bf811): Skills says the stop now awaits only the close of its rebuild queue (≤27 ms) and `await watched.stop()` of each kept watch, a call on the ONE host FolderWatcher actor. Skills next: starts the watch stops in a task (a close does not wait; safe, the queue is closed and the follow flag is off) and measures each part (the close, the watch stops). Asked FolderWatch (agentviewkit-0b): does a stop rebuild the shared stream at once; can removes coalesce into one rebuild like the adds, and can a stop return when its folder is out of the set? Take both ids at the next Skills / FolderWatch pin and measure the 19 suites again.'
  timestamp: 2026-12-09T00:46:50.771422+00:00
- actor: claude-code
  id: 01m9c49tcx6pqxr6n16mcnma1n
  text: 'FolderWatch (agentviewkit-0b) answer: a `stop()` does NOT rebuild the stream; the wait is the HOP: `WatchedFolder.stop()` awaits `watcher.remove(sink)` on the one actor, behind other sessions'' rebuilds and marker passes. The router remove is lock-protected (already used without the actor by `deinit`, `removeWithoutWait`). FolderWatch''s lane: `stop()` returns without waiting for the actor (router remove at once → no more events, `changes` finished, the folder gone from states; the end of an empty stream queued on the actor later), with a test that a stop returns while the actor is busy. Take that id with Skills'' stop-in-a-task id; then measure the 19 suites again.'
  timestamp: 2026-12-09T00:47:20.989219+00:00
- actor: claude-code
  id: 01m9c4fvdcxgz6znn1s93jcw14
  text: 'Stamps (lane K, Skills 28bf811): 7 slow stopWatching() calls began within 3 s and ALL ended within 1 s after 47–50 s: ONE actor turn held the FolderWatch actor ~50 s (a real llama.cpp model was loading in the same seconds). FolderWatch (agentviewkit-0b) has its lane name each blocking synchronous call on the actor''s queue (the FSEvents stream start via fseventsd; the old stream''s FSEventStreamStop/Invalidate, which can wait for callbacks in flight; the marker chmod/stat/open/readlink) and propose moving the stream start/stop off the actor (the actor only swaps state). An ADD (a session start) waits behind the same turn, so the stop fix alone is not enough. Next measure: if a wait over 5 s shows, `sample` the test process during it (filtered run only) to name the call.'
  timestamp: 2026-12-09T00:50:38.636964+00:00
- actor: claude-code
  id: 01m9c5ce1a9avwjbnmpcsbmbar
  text: 'FolderWatch main ed8d268 (104 tests, no public API change): `WatchedFolder.stop()` no longer waits for the actor. The ~50 s turn, from the code (no sample yet): most likely the END OF THE OLD STREAM at each rebuild, on the actor: `FSEventStreamFlushSync` waits for fseventsd AND for each pending callback (`router.route` with file probes), then `FSEventStreamStop`. Other candidates on the actor: `FSEventsGetCurrentEventId()`, `FSEventStreamStart` (6 s per start measured), marker stat/chmod, absent-folder probes. FolderWatch''s next lane: the old stream''s flush/stop/invalidate/release on a separate teardown queue; the actor only swaps state; then the start. MEASURE (host side, no FolderWatch change): in the measure run, give `FolderWatcher(events: TimedFolderEvents(SystemFolderEvents()))`, a test wrapper of the public FolderEventService/FolderEventStream protocols that logs the duration of each currentEventID/startStream/writeMarker/end. Use it in the next 19-suite measure (lane hc9q8th), with FolderWatch ed8d268 (or the teardown id) and the Skills stop-in-a-task id.'
  timestamp: 2026-12-09T01:06:15.210057+00:00
- actor: claude-code
  id: 01m9cq3gp2dzqy2h04770fy0f4
  text: 'Lane hc9q8th measure (FolderWatch bffb8f4 + Skills 9aeb145, 227 tests / 23 suites, remote m3u1, 175.5 s): skills stopWatching longest <1 ms (was 49.8 s); makeSessionRules longest 71 ms; watch stops longest 35 ms. NEW hotspot: FSEvents `currentEventID`: 782 calls (one per ADD, inside the actor turn, FolderWatcher.swift:579), 39 over 1 s, longest 8.1 s, 160 s total; startStream 2, longest 1.28 s. FolderWatch card ^afd0rnm (in review): the read leaves the actor to its own queue, concurrent adds SHARE one read (N adds → at most 2 reads), and the stream start leaves the actor. Take its id at the next pin and measure again (z45pcx5''s lane).'
  timestamp: 2026-12-09T06:15:57.378493+00:00
- actor: claude-code
  id: 01m9fv9xnccrsa15zpg5fdb60f
  text: 'TRIAGE 2026-12-10: STALE — a snapshot of the state on 2026-12-07 (main f902f49c). Its branches and steps have since landed or moved on (settings-external ^89wnkyh, child-run templates ^m9778hf, step 3 ^zjbkcwk, the rule gate ^bvb4ck3, origin/main now b1f2493c), and its open items each have their own card. Nothing in it is still a work item.'
  timestamp: 2026-12-10T11:27:04.876311+00:00
position_column: done
position_ordinal: ffffffffc180
title: HANDOFF 2026-12-07
---
## Why
The user moves sessions to another computer (2026-12-07, through the coordinator). A new session starts with no memory. This card is the whole state of the work of this repository at 08:55 CST. Read it first, then the cards that it names.

## `main`
- `origin/main` = **f902f49c** (code). The full test of f902f49c on 68582cb2 + its three commits was green: 3387 tests in 365 suites.
- **Tested pins of `main`** (`Package.resolved` is gitignored; set these by writing the full ids into the file, because `swift package resolve <name> --revision` fails): FoundationModelsACP cfd37917, ACPClient 35b2dd02, Agents b60bdf10, Cluster aa4c0bf7, CodeContext a2e2ca61, Decision cf9add9c, Extras 39db949e, Hooks 35e88109, Kanban 58b1a9c5, LlamaCpp 1f80d6c8, Marketplaces dbc53301, MetadataRegistry 6514a953, Multitool 73c22ce3, Ranker ddb39a17, Router e82be3df, Rules 2ec4db72, Skills 85a1122e, mlx-swift-lm fe79df96, swift-sdk 0286fc26. A copy of the file on the old Mac: /private/tmp/claude-501/s/005059072056/scratchpad/main-68582cb2.Package.resolved.
- On `main` since this morning: the common move (2f44b617 ^85vyvwt, 1310adb9 ^jwb3qxw), step 2 (492ef271 ^576ppjf, 68582cb2 ^rvkztte), and 3ada4662 ^yp31pgv, 73f82711 ^ghbbv6h, f902f49c ^6ragbvy.
- These cards are on `main` but NOT reviewed yet (their column is wrong, or they are in `doing`): ^85vyvwt, ^jwb3qxw, ^576ppjf, ^rvkztte, ^yp31pgv, ^ghbbv6h, ^6ragbvy. Review each with `review sha <its commit>~1..<its commit>`.

## Branches on GitHub (each is NOT on `main`)
| Branch | Commit | Base | What | Tested | Next step |
|---|---|---|---|---|---|
| `wip/settings-external` | 9260a96c | 68582cb2 | ^89wnkyh: each `settings` mutation refuses an `external` viewer (`EXTERNAL_CLIENT_READ_ONLY`). RED proven over the real tunnel. | Full test green on 68582cb2: 3390 tests. | Add the read refusal (see the decisions), rebase on `main`, one full test, push. FIRST PRIORITY (security). |
| `wip/shell-lease-findings` | 2110994b | 1310adb9 | ^dj718vb review findings (the folder that the store uses; one helper; the link to the default folder gets the modes; security), ^4f67w8y the missing gate test. RED proven. | Shell suites green; NO full test. | Rebase on `main`, set the pins, one full test, push, review. |
| `wip/child-run-templates` | 0ce36d5e | 68582cb2 | ^m9778hf security: a child run cannot write template syntax; each key is quoted; the `writeServers` helper. RED proven (the attack works end to end). | **NOT BUILT, NOT TESTED** (one wip commit). | Build, related suites, split into three commits, one full test, push, review. The full plan is on ^m9778hf ("implement — paused"). |
| `wip/one-history-read` | a476c123 | 68582cb2 | ^61z6qzq: one function reads a history for search, resume and export; the launch reads only the needed journal lines. | Full test green on 68582cb2: 3388 tests. | The measurement on the real sessions (needs the old Mac, see below), rebase, one full test, push. The cost of 1.5 times the launch CPU is accepted by the coordinator. |
| (none) | — | 68582cb2 | The Multitool security move: Multitool a95e3a06, Extras 6019426, swift-sdk 0286fc26, Router e82be3df, registry 6514a953. No code yet; one test does not compile (`TerminalStreamTests.swift:664`, "extra argument 'maxSize'"). | — | See the order. The facts are on 01M975DGY1TPG5RXXQ7HAY96A5. |

## The order of the open work
1. Push `wip/settings-external` with the read refusal (security).
2. Push `wip/child-run-templates` and `wip/shell-lease-findings` (security), then review them.
3. The Multitool security move (above): the access source for `sessions` and `snapshots` with ONE directory (hay96a5), the four shell tests and the doctor count of `output/` (a8fa6er), the MCP connect rules (9pg6dpr), the gated HTTP elicitation test (v2cjdg4; the hooks are in a95e3a06).
4. Push `wip/one-history-read` after the measurement.
5. Step 3 (zjbkcwk): registry ad82d0a or later, Multitool 5a8dc086 or later (its step list: Multitool card 01M96MB2X8XRYCFGSF83SZPSZN, A1 to A6, B1 to B3), Skills, Agents, Rules, Kanban 508ac54 or later, FoundationModelsACP f7fc2aa or later. With it: the second search port and two lists (2t1ntjz, nhc4pkf), `read session` (rsq4fbr; a hit with no entry id gives `null`), the stable cursor (2zsmqmd), the board removal (ye1dsjb), the access closure `canSeeTarget:`.
6. ^zq7zaf4 (the profile layer of Marketplaces: `prepareSnapshots()`, `updateAutomatically(reporting:)`, `MarketplacePolicy(environment:)`), then k3r9xz2 (no reset).
7. The rule gate wiring: `RuleGate` of Rules (one for each session, for the Router hook, Multitool and the tunnel). Today NO rule check runs on any path (`AgentRules.swift:61` gives `checker: nil`).
8. The host gate of the tunnel (8zqs0tx), when Extras has `GraphQLFieldOperation` and the field marks.
9. The direct tools setting (0scg71p) and f30z24s.
10. The `setting` noun (no card yet; see the decisions), the profile operations (zqztm1c), pages of 10 (gpn3sk6), the reasoning effort (cy1n4v1), the live `enabled` of an MCP server (6fqdevg).
11. The rest of the board: mmvyrnk, 76jmcen, rd5che3, 0apddfw, 3qqc60w, fqdjsh5 (Agents), gx946xf (Router), 192zxwt, qrhr10r, zdqfmvf.

## Decisions that are not in code yet
- User: "Keep everything": nothing removes a shell log or an output file.
- User: "Keep it as today": each connection that knows a session id can call each ACP method on it (192zxwt documents it).
- User: "Yes, the same checks": work that a `userDevice` viewer starts through GraphQL gets the same hooks and deny rules as a tool call; no permission question.
- User: direct tools are `sessions`, `agents`, `skills`, chosen by the setting `tools.direct`; the set of a run by a second key with today's set as its default; no tool default.
- User: pages of 10 with a stable cursor; `find` is an alias of `search` on each noun.
- User: `enable` and `disable` are standard operations; `saveProfile` and `profileNotes` go away; no reset of marketplaces; `setting` is a standard noun (`list settings`, `show setting`, `search settings`, `edit setting`, `remove setting`). The coordinator wants a design before code: the id (key path), `layer`, no `add`, no `enable`/`tag` (a stated exception), the smallest safe form of `remove` of a section, secrets, and what `query settings` becomes.
- User: the default session title keeps its count (Router).
- Coordinator: an `external` viewer gets NO read of `settings` (`UNTRUSTED_CLIENT`, as `mcpServers`), with a failing test over the real tunnel first (the `env` of an MCP server; the project settings of a folder that it does not own). Goes into the push of `wip/settings-external`.
- Coordinator: `cluster.password`, `cluster.adminPassword`, `cluster.sshKeyPassphrase` must be secret keys; a key declares that it is a secret in the one settings schema (no list by hand). Needs a card.
- Coordinator: a search hit with no entry id gives `null` (with the Multitool `String?`).
- Coordinator: the reasoning effort moves to the session item.
- A new finding (not a card yet): the `agents` and `rules` tools have no check for a child run; a child run can write `AGENT.md` (a template) and rule files at the user layer. Needs a security card.

## Ids of other packages that we wait for
- Marketplaces: the profile layer and the reset removal (^zq7zaf4, k3r9xz2).
- Extras: `GraphQLFieldOperation` and the field marks (8zqs0tx).
- Rules: `RuleGate`.
- Multitool: the `mcp server` noun with `tags`, `secretEnvNames`, `MCPServerConnections`; `entryID: String?`; Multitool with swift-sdk a8a0126 (then the cancel test of v2cjdg4).
- Router: the cancel during a compaction (^yp31pgv), gx946xf.
- Agents: fqdjsh5.

## What needs the old Mac
- The measurement of the launch reconcile on the real session folders (^61z6qzq): count the sessions and turns, the median and largest journal, CPU and wall time before and after. Do it on a COPY in a temporary folder; never write to the real folders. It cannot move, but it can wait; `wip/one-history-read` waits for it.
- Nothing else of this repository needs the old Mac: the tests use temporary homes and scripted models. The keychain is only read in tests with test items.

## Rules of this repository (from the memory of the old session)
- At most 2 Swift builds at the same time; one shared lock for worktrees.
- Push only when the full local `swift test` is green on the tree that is pushed. Never wait for CI.
- Review only this repository; never commit to another one; a sibling with a live session gets a message.
- Tests use temporary homes, open no window, take no focus.
- The product is not shipped: ask before a migration.
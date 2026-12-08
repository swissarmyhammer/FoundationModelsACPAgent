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
position_column: todo
position_ordinal: b680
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
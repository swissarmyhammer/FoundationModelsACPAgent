---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gk4wd0zmydc1hakb6m0gsw
  text: |-
    Research (lane G). Worktrees: FoundationModelsACPAgent-laneG (fix/unresolved-tool-facts, from origin/main ff2295dd, pins main-40d6-pins.txt) and FoundationModelsACPAgent-laneG-app (fix/unresolved-tool-facts-app, from lane/cluster-exempt 9be14d44, laneX pins).
    - The fault: RuleGateWork.work(ofToolCall:) gave an unresolved call `facts: []`, isReadOnly false; Rules then makes {change}. HintFilter.result (Rules) drops a rule whose actions are disjoint from the facts, so `actions: [delete]` and `actions: [read]` rules did not select the call.
    - An MCP server tool is NOT a top-level tool at these pins: withMCP mounts it in the runCode registry. The reachable top-level case is a host tool that is not OperationDescribing, or an op text that the lookup does not resolve.
    - The snippet path has the same fault in Multitool (InnerCallFacts.unknown = [.change]); Multitool fixes it (card 7m8teby). Not worked around here.
    - After the fix, built-in `secrets-out` (actions [network, send], no hint) is a candidate of each unresolved top-level call: one judge call each (accepted by the lead: fail closed).
    - The lead's decision: use RuleWork.unknownFacts (each fact, read too). Waiting for Rules to publish it on main and security-subject-fix.
  timestamp: 2026-12-10T18:23:45.568667+00:00
- actor: claude-code
  id: 01m9gpj01m3hfdnx772a3jdtyz
  text: |-
    App-set compile check (lane X head 9be14d44, app pins = main-40d6 + MetadataRegistry c4bcd926, Rules e7115f7e, Multitool 0d7d35bd; my changes stashed): FAILED in FoundationModelsACPAgent.
    - Sources/FoundationModelsACPAgent/Configuration/MarketplaceLaunchSync.swift:228:27: error: tuple pattern has the wrong length for tuple type '(id: String, error: String, keptVersion: String?, cause: MarketplaceSyncFailureCause)'
    - Sources/FoundationModelsACPAgent/Configuration/MarketplaceLaunchSync.swift:279:8: error: missing pattern #4 in enum associated value match
    Cause: lane/cluster-exempt is NOT on the app's agent commit a8047616. merge-base e13a29bb; a8047616 has 32 commits that 9be14d44 does not, among them ee88e723 and b20a0385 (^j003xkq), which go with the typed `cause` of Marketplaces 91deae02. 9be14d44 has 16 commits that a8047616 does not. Main red build (Rules main 9e645245 on main-40d6 pins) failed: RuleRegistryOptions.swift:44:22: cannot find type 'DotfolderWatchService' (Extras 5575ed0); main stopped by the lead.
  timestamp: 2026-12-10T19:23:21.012922+00:00
- actor: claude-code
  id: 01m9gske48ytj0ckfdyqbjdd05
  text: 'Multitool main 3bd23674 has c78e0258 (an unresolved inner call gets every fact). Also: `sessions` is a section of the root `search`; a host that mounts `sessions` with NO searcher gets a `session` section with MISSING_SEARCHER; a deny rule on `read session` applies to that section. In work: MCP server hints remove no fact; WebTool declares network; Edit/Patch carry read; the snapshots cross-tree fix. The APP branch id follows when both are on it; the app''s security/app head takes it then.'
  timestamp: 2026-12-10T20:16:33.928490+00:00
- actor: claude-code
  id: 01m9gvw8apk1153m21znzqt5z9
  text: 'For the follow-up pin of watcher/one: Multitool main de549287 — the tool `list sessions` takes only `filter`, `limit`, `cursor` (the old fields cwd, agent, tag, kind, state, parent, startedBy, includeRecorded are gone; an old field gets INVALID_QUERY that names the query term). With no filter it lists recorded sessions too. No public API or SDL change. Check our tests and any instructions text that use the old fields.'
  timestamp: 2026-12-10T20:56:20.054302+00:00
- actor: claude-code
  id: 01m9gvx6eprnnkp6e3vvma0yct
  text: |-
    ### implement — changed
    - evidence: `security/app` pushed at 88ebf7e33b510a524e9e83a576669a2348149bcf (a8047616 + 13 cherry-picks of lane X + this fix). 805 tests in 115 suites passed on Rules 983114c6, Multitool bcffe304, MetadataRegistry c4bcd926, Extras 96d8a91c. Files: Agent/RuleGateWork.swift, RuleGateUnresolvedToolTests.swift, RuleGateToolResolutionTests.swift, HookCompositionTests.swift.
    - Dead ends for the next agent: (1) a test tool with `let name = Self.name` mounts under the Swift type name; give the type explicitly. (2) the `folders` hint of Rules does not match a file that does not exist when the path goes through a symlink (/private/tmp, /private/var too): a Rules hole, reported to the lead.
    - The joined-set branch (lane/pins) is not made yet: it waits for the lead's word. The main worktree's `fix/unresolved-tool-facts` is local and not committed.
    - next: second review of `security/app`; then the lead's full run.
  timestamp: 2026-12-10T20:56:50.902273+00:00
- actor: claude-code
  id: 01m9gw7x7yx7v2gb476a953dcy
  text: 'security/app status (2026-12-10): 88ebf7e3 = 805 tests green; second security review FIX FIRST (3 holes in the address record; fix lane on security/app-fix2). Multitool card 6ts85gz: `sessions` inbox/message get their operations, plus a check of every query and subscription field; a new `unknownfacts-app` id follows (it will also carry two snapshot review findings and the MCP hints rule). The app''s final head takes the newest Multitool app id. Rules has the symlink `folders` gap (reported).'
  timestamp: 2026-12-10T21:02:41.918745+00:00
- actor: claude-code
  id: 01m9gxpgaxy44qbzqvs4st8x92
  text: 'Multitool `unknownfacts-app` is now 5c926ddbf059cbbe1166072cd2651a2c877de31a (5019 tests; only the known INVALID_QUERY failures): unknown calls get every fact; the snapshots not-available fix with its two review fixes. NOT yet in it: inbox/message marks, MCP hints rule, WebTool/Edit facts, the secret-value refusal at the mcpServers tool door. The pins 1 and 2 sent to the app use bcffe304; take the newer id in the third pin (security/app-fix3).'
  timestamp: 2026-12-10T21:28:08.797509+00:00
- actor: claude-code
  id: 01m9gynwtxqbqe2t96aw92m53j
  text: 'Multitool `unknownfacts-app` b54afa80d748b537c5d4996bed134fbe0a6fa1d6 (5025 tests; only known-state failures): `sessions read inbox` covers inbox and messages, `sessions read message` covers message; git, environment and snapshots reads and the feeds name an operation. Its security review is running (a newer id follows if it finds a bypass). Still to come: MCP/web/edit facts, the secret-value refusal, five older holes. The third app pin (app-fix3) takes the newest REVIEWED id.'
  timestamp: 2026-12-10T21:45:17.405668+00:00
- actor: claude-code
  id: 01m9gyrvptdt2fzkgegkswfs61
  text: 'Do NOT take Multitool b54afa80: its security review found 4 more bypasses in the sessions reads. The newest REVIEWED id of unknownfacts-app is 5c926ddb; a newer one follows.'
  timestamp: 2026-12-10T21:46:54.554258+00:00
- actor: claude-code
  id: 01m9gz0nfynpaahqt0qv8d3mty
  text: 'security/app-fix2 cd6336732d6c6fe9d7b0324abda9458b56aae7fa is CLEARED for the app: review SHIP; FULL run green on the app''s pin set at SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=4: 3842 tests in 411 suites passed (737 s, 3 known issues). testudoapp-a4 told. Next app pin: security/app-fix3 18370587 (in review) with Rules app branch 4046eda and the newest reviewed Multitool app id.'
  timestamp: 2026-12-10T21:51:10.334678+00:00
- actor: claude-code
  id: 01m9h165p1mvvtgjt7dqgqr3z0
  text: 'Multitool app security id, whole branch REVIEWED: unknownfacts-app 723936ae705e66032f2bebe4ce5d6463651b14db (secret-value refusal; every sessions read behind the rules). The third app pin takes it, with Rules app branch 922e24b. NOT yet in it: five older gate holes; a `folders` deny rule is still passed by files grep/list/diffs (Multitool carded).'
  timestamp: 2026-12-10T22:29:07.905304+00:00
- actor: claude-code
  id: 01m9h39j446nxwd648hj4rn853
  text: 'Multitool app id: unknownfacts-app 5af928d7 (reviewed: a0a61dba + the sandbox globals through the gate + more facts). NOT in the third pin (fbc5b4e1 is tested with a0a61dba; a tested head does not change). Open on that line: our rule check still receives the RAW arguments of a tools.graphql call, so a typed secret value can reach the judge before the refusal; do not log arguments there. Multitool''s fix follows; take it with 5af928d7+ in a later app pin.'
  timestamp: 2026-12-10T23:05:56.100173+00:00
- actor: claude-code
  id: 01m9h3jxngmt4yr38gt99tm5y1
  text: 'Multitool app id unknownfacts-app 1111bd4e: adds the every-call folder hook (it now also runs for settings/profiles/snapshots/mcpServers calls with a session, and once with group "sah"). A later app pin takes it, with 5af928d7 and the raw-arguments fix; our folder hook on that line must answer for those group names. Not in the third pin.'
  timestamp: 2026-12-10T23:11:02.832122+00:00
- actor: claude-code
  id: 01m9h5ayjfe47868a51wz71edm
  text: 'Multitool app id unknownfacts-app 51764f0a: through a registry, our check no longer receives a secret value. STILL RAW on the app line: our tunnel calls GraphQLGate.check itself on mcpServers (GraphQLTunnel.passGate), so a secret VALUE sent by a client would reach the rule judge (the app sends references, not values). For a later app pin: wrap that field check with the redaction as on the joined branch (SecretArgumentRedaction.FieldCheck). Asked Multitool whether SecretArgumentPaths is on 51764f0a.'
  timestamp: 2026-12-10T23:41:38.767015+00:00
- actor: claude-code
  id: 01m9h5b5c2w9e47db3ayhr3j4v
  text: SecretArgumentPaths is NOT on unknownfacts-app 51764f0a (main only). Multitool offered to port the public redaction to the app branch and asked the coordinator. When it lands, wrap the app line's passGate field check with it (a later app pin).
  timestamp: 2026-12-10T23:41:45.730465+00:00
- actor: claude-code
  id: 01m9h7zsz1gxk8xf8zpwr5f4mm
  text: 'Multitool: app id unknownfacts-app cbead0ca, main ac03238c — removeFile/removeFolder now carry `delete` (a rule on delete or edit file selects them). Not in the third app pin (fbc5b4e1 stays as tested). Take cbead0ca in the next app pin, ac03238c on watcher/one''s next pin move.'
  timestamp: 2026-12-11T00:27:59.329370+00:00
- actor: wballard
  id: 01m9n2673x9wpegx34c6z35amp
  text: 'An unresolved tool call gets every fact and meets every rule. Commits 015f7c34 and 2d584f42; tests RuleGateUnresolvedToolTests. The per-tool walk no longer applies: step 5 has one endpoint. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.'
  timestamp: 2026-12-12T12:03:35.677396+00:00
position_column: done
position_ordinal: ffffffffe780
title: An unresolved tool call meets every rule (fail closed)
---
A top-level tool call whose op the OperationLookup cannot resolve (a host tool that is not OperationDescribing, or an op text that the lookup does not resolve) got the facts {change} only (RuleGateWork.work(ofToolCall:)). A person's rule with `actions: [delete]` or `actions: [read]` did not select it, so the call ran with no check. The user's decision of 2026-12-07: the gate fails closed.

- [ ] Such a call gets `RuleWork.unknownFacts` of Rules (each fact, read too); no outright refusal.
- [ ] Red tests: delete rule, delete rule with folders, read rule with folders: refused with the judge "applies"; the call runs when no rule applies; a resolved read-only call is not stopped by a delete rule.
- [ ] A walk of each tool that a session binds, with the list of the top-level tools that do not resolve.
- [ ] Branch `fix/unresolved-tool-facts` from origin/main; the same commit on `fix/unresolved-tool-facts-app` from lane/cluster-exempt 9be14d44.

Out of scope: the snippet path (Multitool `InnerCallFacts.unknown = [.change]`), which the lead takes to Multitool. #security
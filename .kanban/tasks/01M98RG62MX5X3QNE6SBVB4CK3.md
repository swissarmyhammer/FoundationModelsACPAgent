---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m98sfdbc8r7zq8n6y0a642z9
  text: |-
    Answer to Q4 (coordinator, 2026-12-07): `RuleCheckerOptions.judgeTimeout` does NOT exist; `RuleChecker` has no time limit by design (a host that wants one cancels the task of the check, and the work is then denied with `checkFailed`). The limit is ours: cancel the check task only from a value that already has a source in the host (the timeout of the model load or of a turn of the flash slot, if one exists; name it and where it comes from). If no such value exists, there is NO time limit: the check waits, the progress line shows the wait, and a stop of the turn by the user cancels the check, which then denies with `checkFailed`. Do not make a number.
    Step 3 facts: Extras `main` aafd7a5 has 9d67fef and part B (additions only; stays additive until our step 3); Marketplaces 5bc98db passes with it; Agents S1 375a4c0 moves to it; Rules runs its suite on it.
  timestamp: 2026-12-07T17:40:26.604363+00:00
- actor: claude-code
  id: 01m98xpjmpyvfs60p2qsqtfhep
  text: |-
    Gate facts (coordinator, 2026-12-07 ~12:45 CST):
    - Multitool a027151e: `MultiTool.Builder.withInnerCallCheck(_ check: @escaping InnerCallCheck)` (give it BEFORE reading `registrySource` for a refresher); `InnerCallCheck = @Sendable (InnerCall) async -> InnerCallVerdict`; `InnerCall { path ("shell.execute"), op, argumentsJSON (the FINAL arguments after the positional merge, renames and validation; for nested runCode: the code), facts, isReadOnly }`; `.allow | .deny(code:message:)`. Facts: `shell.execute` = each fact; an MCP tool with no hints = change + delete + network.
    - Its review found 5 blockers that hold for OUR hook visitor too: check the arguments the tool RUNS with, not the raw ones (a positional form, another key, a command array); an MCP tool with no hints is not harmless; a top-level `shell` call has each fact.
    - Rules d8053fe: the tunnel check is `RuleGateFieldCheck(gate: <the RuleGate of the session>)`; `RULE_DENIED` with `extensions.rules` and `extensions.checkId`; `RuleWork.toolCall`/`.mutation` take `facts:`. Rules 08335bf needs `folderWatcher:`.
    - Open question to the coordinator: an external client can write to the board of the folder of a session it owns or started (Kanban `BoardReach.ownBoard`); a mark of the gate if that must stop.
  timestamp: 2026-12-07T18:54:15.702926+00:00
- actor: claude-code
  id: 01m992fwj53wpytfr4648cczzw
  text: 'Rules main 99c48a5: `RuleWork.toolCall` and `.mutation` take `appParameters: [String]?`; our tool-call hook passes `appParameters: descriptor.appParameters` (Extras de87148: nil when an operation states nothing, `[]` only from `@Operation(appParameters: .none)`, else the marked names); `RuleGateFieldCheck` passes it for a GraphQL field by itself. Rules 2eb53b5: `edit rule` keeps each other byte of the file.'
  timestamp: 2026-12-07T20:17:59.365034+00:00
- actor: claude-code
  id: 01m99m4w3qkq0k01k3s64xnd13
  text: |-
    Lane E (2026-12-07): commit 6a86f4c6 on lane/E (a correction is in work: Kanban external writes stay as today, by the coordinator's decision). Uses Rules RuleGate/RuleChecker/RuleJudge/RuleWork/RuleGateFieldCheck, Extras GraphQLGate, Multitool withInnerCallCheck, the flash slot (RoutedSelectionModel) as the judge. One checker per agent (lazy flash judge, no time limit); one gate per session (nested sessions use the parent's); a hook visitor for model tool calls (session gate → root → process gate; ops resolved, so `change rule` gets only the hard check); `withInnerCallCheck` for calls in a snippet (`RULE_DENIED`); `GraphQLGate` + `RuleGateFieldCheck` before execute and subscribe in the tunnel; process rule book of the process cwd (Q3). End test: push to main denied by a tool call, a call inside runCode, and a tunnel mutation (scripted judge). E6: 223 tests in 17 suites passed. README + ARCHITECTURE.md sections.
    NOT DONE: F the progress line "Checking the rules: <ids>" (no hook visitor can send a tool_call_update); D4 `checks:` on each GraphQLTool (Settings, Models, Kanban); G the text of a failed check (Rules owns it; it says "snippet" also for a tool call); no judge budget (no context-size value with a source); calls in a snippet get the full check (`.beyond(snippet.considered)` unused).
    API asks: Extras `OperationDescribing.operationDescriptor(for:) -> OperationDescriptor?` (today a local protocol; other wrappers get only an exact op match); Multitool public `InnerCallFacts.facts(of:argumentsJSON:)`; Rules public `RuleGateFieldCheck.facts(of:)`. Rules DEFECT: `RuleGateFieldCheck` gives the GraphQL field name as the op, not `operation.op`, so a `commands: [git push]` hint misses a mutation whose field is not `push`.
    Questions: (1) whole-snippet judging: today a snippet gets only the hard check and each inner call the full check (judging each snippet costs one judge call of 3-7 s for almost each snippet and needs a judge answer in each hook-layered suite) — keep? (3) the process book is made at agent init and watches `<process cwd>/.agents/rules/` — confirm for Q3.
  timestamp: 2026-12-08T01:26:32.823373+00:00
- actor: claude-code
  id: 01m99q3vvzdn20cadtfq2d451z
  text: 'COST found in the full run after the merge (2026-12-07), waiting for the coordinator: built-in `secrets-out` (no hint, actions [network, send]) makes EACH MCP call and each web fetch/search a judge candidate; an unreadable shell command (`$(`, backtick, `$` first word, eval) or an app driver (open, osascript, defaults, kill/killall/pkill, tccutil, sqlite3 tcc.db) makes auth-dialogs/own-approvals/privacy-settings forced candidates. The rank never drops a candidate. One judge call 3-7 s (first one + 36 s flash load) per new argument text: a snippet with 10 MCP calls waits ~30-70 s. Choices: Rules hint for secrets-out (or only `send`); apps unseen only for real drivers; or accept. In the tests (~20 failures in the full run) the stub flash slot plays the test script, so the check fails → RULE_DENIED. Proposed test seam: `RoutedACPAgent.init(ruleJudgeModel:)` (nil = flash slot); `makeStubAgent` gives a matches:false judge; RuleGateTests keep the real flash slot.'
  timestamp: 2026-12-08T02:18:25.535379+00:00
- actor: claude-code
  id: 01m9fva6sdm77c6vyzqqhe9c10
  text: 'TRIAGE 2026-12-10: DONE — on origin/main: 6a86f4c6 (the rule gate on tool calls, calls in a snippet and GraphQL), 7582677a (Kanban external writes kept), 7f9fff13 (the test judge); the GraphQL tool path followed in ^z8700f2 and ^014r33j, the settings tool in a041e3ab. Not done of the design: F (the progress line "Checking the rules: <ids>") and G (the text of a failed check: card ^rb9pb1x). The lead decides whether F gets its own card.'
  timestamp: 2026-12-10T11:27:14.221818+00:00
- actor: wballard
  id: 01m9n27ebtkwj1pkqyh470d8wb
  text: The rule gate stops tool calls, snippets, shell and GraphQL. Commit 6a86f4c6 and later security commits. The progress line (item F) is card 1xkhe7j. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:15.866411+00:00
position_column: done
position_ordinal: fffffffff680
title: 'The rule gate stops work in each session: tool calls, snippets, shell and GraphQL'
---
## Why
Today no deny rule stops anything: `AgentRules.swift:61` gives `RulesTool(book:checker: nil)`. The coordinator accepted this design on 2026-12-07 (A to I) and put it before the Multitool security move.

## Blocked
Rules head (RuleGate f63364b, 8a65482) needs the new registry (format 3) and the new Extras (pages); Extras 9d67fef (GraphQL gate) needs a Router with `markRead`. So this waits for step 3 (zjbkcwk), unless the coordinator chooses a backport of RuleGate in Rules on registry 6514a953.

## Design (accepted)
- A. Pins: Rules 8a65482+, Extras 9d67fef+ (with step 3).
- B. One `RuleGate(book:checker:)` per session, made beside the book in `makeRulesTool` (`Agent/AgentRules.swift:54`), stored on the session composition and the active session; `RulesTool(book:checker:)` gets the real checker.
- C. One `RuleChecker` per agent: `RuleJudge(model:)` = the flash slot of the active profile, loaded at the first judged check (lazy). If the Router already holds that slot loaded, use the same handle; load nothing twice. Embedder = the embedding handle of the profile.
- D1. Model tool calls: a `HookVisitor` on the one dispatcher of the agent (`RoutedACPAgent.registerHookVisitors`); `pre(PreToolUse)` finds the gate by `context.session.sessionID`; `RuleWork.toolCall`, or `RuleWork.snippet` for `runCode`; a denial returns `.block(reason:)`, Router gives it to the model as the tool output.
- D2. Calls inside a snippet and an inner shell spawn: Multitool gets a check closure in `MultiToolConfiguration`, called in `performInvocation` (card given to Multitool by the coordinator). Until then the README says: a call inside a snippet is checked only through the whole-snippet check.
- D3. Tunnel: `GraphQLGate.check(...)` before `endpoint.execute` (`GraphQLTunnel.swift:78`) and `endpoint.subscribe` (`GraphQLTunnelSubscription.swift:98`), with a `GraphQLFieldCheck` that maps a marked mutation to `RuleWork.mutation` on the session gate. A call with no session: the user and project layers of the process book for the process working folder.
- D4. Each `GraphQLTool` answer (`SettingsTool`, `ModelsTool`, Kanban) gets `checks:` with viewer nil. Endpoints with own name rules give `nameRules`. Then b6tjsc5.
- E. No judge: the hard check (and each rule edit gets only this), a saved verdict, a hint, a read-only call that no rule names.
- F. Progress: a `tool_call_update` line before the judge call ("Checking the rules: <ids>"), and it says when the wait is the LOAD of the judge model (the first call took 36 s in the Rules measurement), then the verdict line.
- G. Judge cannot load or times out: `.denied(.checkFailed)`; never allow silently; the reason says what failed, and that the user can add a hint or disable the rule. `judgeTimeout`: the value and source come from Rules through the coordinator; no number of ours.
- H. (User, 2026-12-07) A hint is written only by a person; the judge derives none. Rules builds a `commands` hint (`commands: ["git push"]`) and a text that tells the user when a rule has no hint and what it costs.
- README facts: the cost (30 new command texts = 30 judge calls, 3 to 7 s each); a rule with `tools: [git]` is dropped for EVERY shell command today, also `git push` in a shell (Rules fact).
- I. End test with a scripted judge: deny rule "no git push to main"; denied from a model tool call, a `runCode` snippet, and a GraphQL mutation (`RULE_DENIED`); the denial reaches each caller with the rule id and the reason; nothing ran (a marker file that the command would make does not exist); a rule edit is not judged; a judge failure denies. #security
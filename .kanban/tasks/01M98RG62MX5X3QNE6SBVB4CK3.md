---
assignees:
- claude-code
position_column: todo
position_ordinal: bb80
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
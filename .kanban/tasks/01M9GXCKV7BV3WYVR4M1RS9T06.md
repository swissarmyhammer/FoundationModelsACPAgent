---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gywv0q18yn42mrs52bz0xp
  text: |-
    ### implement — changed
    - evidence: branch security/app-fix3 (base cd633673), head 18370587, pushed. 9b179a9d = items 2 and 3 of this card on the app security line; 18370587 = three review findings of cd633673 (^m9df7c5). `--filter 'Rule|Gate|Shell|CatalogGroup|HookComposition|Settings|Secret|MCP|Cluster'`: 810 tests in 120 suites passed.
    - how: RuleWork.shell carries no facts at Rules 983114c6 and no other RuleWork form keeps the commands match with all facts, so RuleGateWork.check sets unknownFacts on the public ActionSubject and calls RuleChecker.check. Rules should add `facts:` to RuleWork.shell.
    - graphql: only a subscription (or a document that does not parse) gets each fact. Each fact on a mutation call broke 10 tests: every built-in rule with an actions hint became a candidate of the whole call, also of a rules edit.
    - next: NOT done: item 1 (InnerCall.isUnresolved, needs a newer Multitool), and the joined-branch line. The card stays open.
  timestamp: 2026-12-10T21:49:04.919503+00:00
- actor: claude-code
  id: 01m9gyzazqsjdpgj0cbc43g429
  text: |-
    Rules fixed the symlink gap: main 1ee6e46, app branch security-subject-fix-app 4046eda (on 983114c6; 638 tests) — also dangling links, ".." after a link, case/Unicode on APFS; an unresolvable path keeps the rule. The app's next pin can take 4046eda.
    Shell facts in Rules (its card 2bft876): fix and tests ready, HELD for a coordinator decision, because the built-in secrets-out rule then goes to the judge for every shell command. Our app-fix3 (18370587) already does the same thing on our side by setting the facts itself; if Rules merges its fix, drop our workaround in RuleGateWork.check.
  timestamp: 2026-12-10T21:50:26.807772+00:00
- actor: claude-code
  id: 01m9gztgztmgfhyftedcs88848
  text: |-
    ### implement — changed
    - evidence: 81b219d6 on security/app-fix3, pushed. The three findings of the review of 18370587: the shell check sees workingDirectory and environment (judge text, fingerprint, paths) on both doors; a command that is not text leaves `commands` unseen; no secret item moves to a server name that holds a `.`. Filter run: 815 tests in 120 suites passed.
    - note: no step redacts call text on the judge path (Rules 983114c6 puts subject.code in the prompt as it is; the audit record holds no code). The environment goes to the judge as the call gave it, as the base did with the whole argument JSON.
    - next: review of 81b219d6. Item 1 (InnerCall.isUnresolved) still waits for a newer Multitool.
  timestamp: 2026-12-10T22:05:17.690649+00:00
- actor: claude-code
  id: 01m9h0as8181syypv225t4qh0n
  text: 'Rules: more folders fixes — main 23ec378, app branch 922e24b: a folders rule is selected when ANY path is in the folder (a move out no longer escapes), a relative path resolves against the working folder, /System/Volumes/Data is folded; a non-absolute folder gives warning RELATIVE_FOLDER. The third app pin takes 922e24b (not 4046eda). Rules'' shell-facts fix (2bft876) waits for the USER''s answer on the judge cost; our app-fix3 already has that behaviour.'
  timestamp: 2026-12-10T22:14:10.433933+00:00
- actor: claude-code
  id: 01m9h10d1agg9ag1papwm8bpkw
  text: |-
    ### implement — changed
    - evidence: 2ff5c3b4 on security/app-fix3, pushed. Re-review of 81b219d6: the gate over-approximates a shell call (raw args as judged text; every command value and every folder value, under each declared alias, top level and in an `arguments` wrapper). Filter run: 818 tests in 120 suites passed.
    - found: a wrapper with no top-level `op` is refused by the host (MISSING_REQUIRED) before the hook; the form that reaches the tool is `{"op":"","arguments":{…}}`.
    - found: tools.shell.execute has no operation declaration, so the snippet door takes the aliases from `run shell` of a ShellTool over the session's shell store.
    - next: review of 2ff5c3b4. Item 1 (InnerCall.isUnresolved) still waits for a newer Multitool.
  timestamp: 2026-12-10T22:25:58.826914+00:00
- actor: claude-code
  id: 01m9h1v5ggzyjrcthb2be17eta
  text: |-
    ### implement — changed
    - evidence: ce02df67 on security/app-fix3, pushed. The gate reads a shell working directory as the runner does. Pins: Multitool 723936ae705e66032f2bebe4ce5d6463651b14db, Rules 922e24b9550a528cbff3a19283ccbcbe03b9d5d1 (nothing else moved). Filter run with SecretArgument|Snapshot: 882 tests in 134 suites passed.
    - next: the full run of the lead. Item 1 is now possible: the pinned Multitool has InnerCall.isUnresolved, and RuleGateWork.work(of:) does not read it yet, so a `first-read` rule misses an unresolved inner call.
  timestamp: 2026-12-10T22:40:35.856273+00:00
- actor: claude-code
  id: 01m9h2h1vfvq0xr07hj4fkad0g
  text: |-
    ### implement — changed
    - evidence: fbc5b4e1 on security/app-fix3, pushed. Item 1 done: an unresolved inner call gets RuleWork.unknownFacts. Pins: Multitool a0a61dbad87004790d4eaec93e53ff0ecf0a6984, Rules 922e24b9550a528cbff3a19283ccbcbe03b9d5d1. Filter run: 883 tests in 134 suites passed.
    - next: the full run of the lead. All three items of this card are on the app security line; the joined-branch line that the card names is not done.
  timestamp: 2026-12-10T22:52:33.007098+00:00
- actor: claude-code
  id: 01m9h3bdnwpgw7kxh2rwy2txfm
  text: 'App line done: security/app-fix3 fbc5b4e1, full run green (3864 tests, width 4, 3 known issues). Not sent to the app as a go: it waits for the USER''s answer on the shell-command judge cost. The joined branch part is with ^znrqqn1.'
  timestamp: 2026-12-10T23:06:57.084974+00:00
- actor: claude-code
  id: 01m9h8x3vrf92zb5n0j166k8q3
  text: 'USER DECISION (relayed by the coordinator, 2026-12-10): shell cost "Yes, fail closed". security/app-fix3 fbc5b4e1 is GO for the app as the third pin (the coordinator tells testudoapp-a4). Rules merges its own shell fix; drop our workaround in RuleGateWork.check when we pin it. Extras order: arguments-only (graphql-arguments-app) first as the fourth pin with Router''s concurrent-call fix, then the combined gate head as the fifth, with Rules and Multitool adapted to fieldArgumentsJSON/rootArgumentsJSON. NEW URGENT: overlapping GraphQL fields let a marked field run with no check (security/app-overlap in work).'
  timestamp: 2026-12-11T00:43:59.736060+00:00
- actor: claude-code
  id: 01m9h9k14czckfttfzpr5wda2w
  text: 'Rules shell fix merged: main bda54a1, app branch f6703d6 (RuleShellFactsTests). At the next pin on each line, take it and REMOVE our workaround (RuleGateWork.check setting subject.facts = unknownFacts) — keep our judged-text/paths work, which Rules does not do.'
  timestamp: 2026-12-11T00:55:57.836690+00:00
- actor: wballard
  id: 01m9n26cbjnm1f2xyjvf16jpap
  text: Shell commands, unresolved inner calls and graphql subscriptions carry every fact. Commit 2d584f42; tests RuleGateShellFactsTests. The joined-branch part no longer applies. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:41.042583+00:00
position_column: done
position_ordinal: ffffffffe980
title: 'Rules miss calls: shell commands carry only `change`; unresolved inner calls and graphql subscriptions are mislabelled'
---
From Multitool (main bb23c247, 2026-12-10). Security.
1. `RuleGateWork.work(of:)` must pass `facts: call.isUnresolved ? RuleWork.unknownFacts : facts(of: call.facts)` (new public `InnerCall.isUnresolved`), or a first-read rule misses those calls.
2. `shell.execute` becomes `RuleWork.shell(command:)`, which carries only `[.change]`: a person's read, delete, network or send rule does not select a shell command (for example "never read files under secrets/" does not apply to `cat secrets/x`). A shell command's effect cannot be known, so it must carry `unknownFacts`. Asked Rules to do it inside `RuleWork.shell`; if not, we pass the facts.
3. Our graphql path ignores `call.facts`, and counts a subscription as read-only.
Also: with this Multitool every MCP tool call has every fact (hints remove nothing); web search/read have read, network, send; many ops gained read, so tests that assert exact facts will fail.
Lines: the joined branch (follow-up pin of Multitool >= bb23c247 and Rules) and the app's security line. Red tests first: a read rule with `folders` refuses a shell `cat` of a file there. #security
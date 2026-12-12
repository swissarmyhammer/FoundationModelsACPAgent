---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9g8j5wg7p5qkkq6txn5z2sh
  text: 'Multitool card 4x41j3j is in work: a public, documented API of the argument paths that carry a secret value. It is one list, from the same source as its door check, with a redact function for variables and for JSON at any depth. The same lane refuses `.external` viewers. Use it when the id comes.'
  timestamp: 2026-12-10T15:18:46.928224+00:00
- actor: claude-code
  id: 01m9ggpecfaq0rpr14yvnbqrvk
  text: |-
    Multitool main 9f32b81f (5404 tests; its security review PASSED) has a public `SecretArgumentPaths` (Capabilities/SecretArgumentPaths.swift):
    - `paths`: the 4 paths `addMCPServer`/`updateMCPServer` × `headerSecrets`/`envSecrets`, as `SecretArgumentPath(endpoint, mutation, argument, inputField)`;
    - `inputFieldNames` and `mark`;
    - `redact(_ arguments: GraphQLArguments)` and `redact(_ value: Map)`. These replace each secret value with the mark in literals, variable defaults, variables, variables given as JSON text (fenced too) and nested lists, at any depth, and fail closed on text they cannot read. Same source as its door check.
    Also:
    - our runCode inner-call check now gets the arguments with the secret values REMOVED;
    - an `.external` viewer is refused like a model; only `.userDevice` may give a secret value.
    Limit: a snippet that BUILDS the field name at run time cannot be read from text, so use the redacted inner-call arguments.
    Our work: call `SecretArgumentPaths.redact` before EVERY place that receives a model's raw call (logs, hooks, telemetry, notices, call recording). Remove `.external`. Write the marker test. Do it at the pin lane, with Multitool ≥ 9f32b81f.
  timestamp: 2026-12-10T17:40:55.311427+00:00
- actor: claude-code
  id: 01m9gk6a3z1xnz55gt2hfhvj89
  text: |-
    Lane S picked up (worktree ../FoundationModelsACPAgent-laneS2, branch lane/secret-redact from origin/watcher/one 40116086; the path ../FoundationModelsACPAgent-laneS holds a stray non-git copy `K` from 2026-12-09, left as it is).
    Pin: Multitool a7a795e6 -> 93c440b4a1a4aaf0154e353e84ea27761be28f03 (main, has 9f32b81f). `swift package resolve` moved no other pin.
    Research (pins Router 9156ebc4, Hooks 35e88109, Multitool 93c440b4, Extras 2ba803a0, Agents a1b38b6b, Rules c0624963) — places in OUR code that get a model's raw call text:
    1. RuleGateHook.pre: PreToolUse.argumentsJSON -> RuleGateWork.work(ofToolCall:) -> Rules (judge prompt, denial reasons -> Hooks log via .block(reason:)).
    2. RuleGateWork.innerCallCheck: InnerCall.argumentsJSON (Multitool already removes the secret values, InnerCallCheck.swift:146).
    3. RuleGateFieldCheck (ToolCatalog field checks + tunnel): GraphQLFieldWork.argumentsJSON with the variables applied — NOT redacted by Extras.
    4. Logs: no log of ours holds arguments. Telemetry: no span attribute is set from arguments (ours, Router, Agents, Multitool). Notices: SessionPersonNoticeSink gets item names only, never arguments. Audit: Rules' RuleCheckRecord holds no code and no arguments (tool+op, fingerprint, denial).
    5. Agents' withCallRecording: not at our Agents pin a1b38b6b (first in fa2f626), and it carries result text, not arguments.
    6. Hook payloads themselves: Router builds PreToolUse/PreToolResult/PostToolUse with the raw text (ToolCallHooks.swift:153,188,226). Hooks has no transform seam; `.replace` changes what runs. In production the only visitors are ours (SnapshotHook ids only, RuleGateHook); registerHookVisitors is internal (tests).
    7. The client tool_call rawInput (ACPEventTranslator.projectToolCall, replay, resume) is the transcript as the client shows it: left as it is (the transcript rule).
  timestamp: 2026-12-10T18:24:32.383133+00:00
- actor: claude-code
  id: 01m9gmcp0hnbz296atatapmvjv
  text: |-
    Pushed lane/secret-redact 07c6d599 (3 commits on 40116086): 54f015dc removes our `.external` checks (^r8pyp20 step A), 9784797e the marker test with an identity stub (RED state), 07c6d599 the shared SecretArgumentRedaction (calls SecretArgumentPaths.redact) at RuleGateHook, RuleGateWork.work(of:), and FieldCheck around RuleGateFieldCheck (registry, settings tool, tunnel). NOT RUN: Multitool 93c440b4 needs Extras >= 379c99a (SchemaOnlyGraphQLEndpoint) and Router >= f67477db (working-directory break); the lead holds those in lane/pins. My worktree Package.resolved has Multitool 93c440b4, Extras 379c99a9a05174f613596abfd82160e886c6eb5a, Router f67477db6b2665b4b3798b0602d428e734739478. The RED run was not seen (the first build stopped at the pin break). Router API asked: card ^74yw8sv (hook payloads hold raw text).

    ### implement — stuck
    - evidence: no run possible until lane/pins; commits 54f015dc, 9784797e, 07c6d599
    - next: rebase on lane/pins, take scratchpad Package.resolved.pins, one run `--filter 'SecretArgumentRedactionTests|SettingsTunnelViewerTests|SessionOwnerTests|SessionAccessSourceTests|ConnectionActorTests|GraphQLTunnelTests|ModelsGraphProfile|RuleGateTests|Hook|Telemetry|Notice|Audit|MCPServers'`
  timestamp: 2026-12-10T18:45:29.745269+00:00
- actor: claude-code
  id: 01m9gmdfkq4n3r3ky4wm14fr4d
  text: 'Lead''s answers: keep the `.external` removal on this branch; the client''s tool_call rawInput is the transcript and stays unchanged; Router was asked for a payload-text seam (^74yw8sv), and the hook-payload marker check gets added when it lands; leave ../FoundationModelsACPAgent-laneS (the lead cleans it up). Plan after the lead says lane/pins passed: rebase onto lane/pins, take scratchpad Package.resolved.pins, then TWO runs of the suite. Run 1 is at the rebased 9784797e (test plus pass-through stub) and must be RED. Run 2 is at the head and must be GREEN. Then push. Waiting for the lead''s word.'
  timestamp: 2026-12-10T18:45:55.960231+00:00
- actor: claude-code
  id: 01m9gmes605dzj700k4nx8pstr
  text: 'Router card wt759m9, accepted: `Router.init(hooks:)` takes `RouterHookSetup(dispatcher:, argumentsView: @Sendable (String) -> String)`, both REQUIRED. PreToolUse, PreToolResult and PostToolUse carry `argumentsView(argumentsJSON)`, and the tool body gets the model''s arguments. A `.replace` with text that came from the view keeps the redaction. Our line, ComposedAgent:273: `hooks: RouterHookSetup(dispatcher: hooks.dispatcher, argumentsView: SecretArgumentRedaction.redacted)`, plus the hook-payload marker test. Lane S takes it in its rebase.'
  timestamp: 2026-12-10T18:46:38.528143+00:00
- actor: claude-code
  id: 01m9gs8qftawhd4pk12ckxhmt9
  text: 'Router main 112a1772 has `RouterHookSetup(dispatcher:argumentsView:)` (wt759m9); its full run on m3u1 was still going when it was sent. Also 8b4251be: a send between sessions of one process no longer waits for FSEvents. Router now tracks Package.resolved with FolderWatch 9bef2c3a. When lane S rebases onto lane/pins: pin Router >= 112a1772 (after its full run is reported green), change ComposedAgent''s `hooks:` line to `RouterHookSetup(dispatcher: hooks.dispatcher, argumentsView: SecretArgumentRedaction.redacted)`, and add the hook-payload marker check.'
  timestamp: 2026-12-10T20:10:43.066527+00:00
- actor: claude-code
  id: 01m9gx4z494p46g3j2vaqptcap
  text: |-
    ### implement — changed
    Pushed lane/secret-redact 42fed96c on watcher/one 0840ebda: 18c78965 (remove `.external` checks), 3f5dc167 (marker test + Router seam, redaction still a stub), 42fed96c (the redaction). Pins: Package.resolved.pins plus Router 112a177267735368531b17b6ab984f2aa1131f84.
    - RED, local, at 3f5dc167: `--filter SecretArgumentRedactionTests` -> 9 tests, 7 issues (hook payloads at all 3 doors, judge prompt of the mcpServers door, 3 redaction unit tests).
    - GREEN, local, at 42fed96c: 9 tests passed.
    - Remote wide filter at 42fed96c: 332 tests in 40 suites, 9 issues; the marker suite passed. All 9 also fail on the unchanged base (card ^tct4078).
    - First remote try hung: the mcpServers TOOL ignores headerSecrets and asks the person to approve; the test client did not answer. The test now declines each question (ElicitationWait.declineEachQuestionUntilIdle) and uses the hook-layered loader.
    - Reported to the lead: the mcpServers tool door does not give SECRET_VALUE_REFUSED. Open decision: ^s8gz3tc (redaction that fails closed blinds the rule gate).
    - evidence: 42fed96c
    - next: review / merge by the lead
  timestamp: 2026-12-10T21:18:34.121096+00:00
- actor: wballard
  id: 01m9n25ezkr35zkck9d40wbcv1
  text: One shared function removes secret values before hooks, judge and logs (SecretArgumentRedaction). Commits 42fed96c and 18c78965; tests SecretArgumentRedactionTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:10.963693+00:00
position_column: done
position_ordinal: ffffffffdd80
title: A secret value that a model types never reaches a log, a hook, telemetry or a notice (D100 d)
---
Multitool main f5e23659 refuses a secret VALUE (`headerSecrets`/`envSecrets`) from a caller with no viewer, or with a viewer of trust `.external`, at each door with `SECRET_VALUE_REFUSED`. It checks the raw document before the parse. But OUR layer sees the model's raw call text first: the runCode inner-call check, the tool hooks, any call log, telemetry, notices, and Agents' `withCallRecording`.

Rule (coordinator, 2026-12-10): for a call that a package refuses with SECRET_VALUE_REFUSED, and for EVERY `headerSecrets`/`envSecrets` input at all, the raw text does not go to a log, a hook payload, a telemetry line or a notice. The TRANSCRIPT is the model's own text and stays as it is.

Work:
- List each place that receives a model's raw tool-call text before the package door.
- Redact the secret-value inputs in ONE shared function, before each of those places. Use Multitool's own list of secret argument paths (asked for); do not copy it.
- Remove `.external` as planned: the external client concept is removed, and Multitool refuses a secret value from `.external` too.
- Test: a model call with a MARKER secret value. Search every output for the marker: each log, each hook payload, each telemetry line, each notice. It is in none of them. The transcript is not searched.

It goes into the joined set's pin lane, with Multitool ≥ f5e23659. #security
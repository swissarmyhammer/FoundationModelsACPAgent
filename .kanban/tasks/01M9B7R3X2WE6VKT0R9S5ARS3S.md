---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9bcy51tred50zmfdj7tvr1w
  text: |-
    Multitool branch `ask-noun-tool` (not on main; merges when our mount is ready, at the coordinator's word). It REMOVES the sandbox `elicit` globals. Prepare on a branch (after lane H merges):
    (1) CatalogContext: `askTool = placement.userPresence == .headless ? nil : try AskTool()`.
    (2) ToolCatalog.composeRest, after `for mount in context.sessionOperationTools { builder.withOperationTool(noun: mount.noun, tool: mount.tool) }`: `if let ask = context.askTool { builder.withAsk(ask) }`.
    (3) ToolCatalog.makeStandaloneTools: OLD `[sessions, models, marketplaces, mcpServers]` → NEW `[sessions, models, marketplaces, mcpServers, ask]`, new parameter `ask: AskTool? = nil`, called with `ask: context.askTool`.
    (4) Configuration/ScriptedElicitation.swift `snippet(asking:…)`: OLD `if (typeof elicit !== "function") { … }` and `const reply = await elicit(\(question));` → NEW `if (typeof tools.ask?.textAsk !== "function") { … }` and `const reply = await tools.ask.textAsk({ message: \(literal) });`; a form: `await tools.ask.formAsk({ message:, requestedSchema: })`.
    (5) Tests (PromptExecution, PromptFollowUp, ElicitationAskerMeta, ElicitationCancelReason, HeadlessCLI): `await elicit("…")` → `await tools.ask.textAsk({ message: "…" })`; HeadlessCLI sees a new no-user hint text; a check of `source` now sees "model".
    After Extras' short form lands, the names become `tools.ask.text` etc. Multitool sends the branch id when its full run ends. NOTE: (3) adds a direct tool in makeStandaloneTools, which TS7 ^hz0xypm later removes (the one mount).
  timestamp: 2026-12-08T17:59:01.434062+00:00
- actor: claude-code
  id: 01m9bea0qgkj3vnnhr97sptwvn
  text: 'Multitool `ask-noun-tool` pushed at b49ce901 (merged with main 5c1e5e7f; 4347 tests in 349 suites, 7 known issues). COMING CHANGE: with Extras'' golden window (99f06b8, our lane K), the snippet paths are SHORT: `tools.ask.text`, `.number`, `.confirm`, `.choose`, `.chooseMany`, `.form` (not `textAsk` …), and the direct op is `ask({ op: "text", … })`. Build parts (4)/(5) on the short names. Multitool re-merges the branch on its Extras pin and sends the new id. Do this card after lane K (the Extras golden window) is on main.'
  timestamp: 2026-12-08T18:22:58.800988+00:00
- actor: claude-code
  id: 01m9bqyf4am5vehs63ajvgtzt6
  text: 'USER DECISION (2026-12-08): "a scheduled task is headless, so not cancelled, elicitation and question should not be available". A session that a SCHEDULE FIRING starts is HEADLESS by user presence, also inside the app: NO `ask` tool, no `ToolContext.elicit` for its tools, no elicitation capability. FACT: lane L''s `launchRootSession` (SessionRootLaunch.swift:58–60) already sets `userPresence: .headless` for EVERY root launch (a firing, and a root launch from the sessions tool; a person in the app uses `session/new` with a client). Today, under headless, an elicit of a tool gets the CANCEL answer at once (ElicitationRelayTests `aClientWithoutTheCapabilityIsHeadlessAndTheToolGetsCancel`). TO ADD with this card (the ask mount): a test that a firing''s session has NO `ask` tool (the mount uses `userPresence == .headless ? nil : AskTool()`), and that an elicit of a tool there gets the headless answer (one form: cancel). Tell Agents and Extras when done.'
  timestamp: 2026-12-08T21:11:26.090661+00:00
- actor: claude-code
  id: 01m9fva3hte254keg003wvc6dz
  text: 'TRIAGE 2026-12-10: BLOCKED ON Multitool merging branch `ask-noun-tool` (b49ce901, 6 commits not on Multitool origin/main; no `AskTool`/`withAsk` on its main) at the coordinator''s word, re-merged on its Extras short names. No AskTool code on our main.'
  timestamp: 2026-12-10T11:27:10.906527+00:00
- actor: claude-code
  id: 01m9g5ty0xfscnv3erret6hsnk
  text: 'Multitool main 984ead5b (5291 tests): the `ask` noun tool is on MAIN. Mount `withAsk(AskTool())` in ToolCatalog.makeRegistry, NOT in a headless session; give the same instance as a direct tool. The `elicit` sandbox global is GONE (no correction) — breaks at RUN time: Configuration/ScriptedElicitation.swift:99-100 (`typeof elicit`, `await elicit(...)`) → `tools.ask.text({ message })` (or the op needed); tests ElicitationAskerMetaTests.swift:198, ElicitationCancelReasonTests.swift:21, HeadlessCLITests.swift:27, PromptFollowUpTests.swift:246, PromptExecutionTests.swift:1202. Ops: text, number, confirm, choose, "choose many", form; snippet tools.ask.text/.number/.confirm/.choose/.chooseMany/.form; direct ask({ op: "confirm", message }); result `{ action, content, reason }`. `context.elicit` unchanged. Do it AT the joined set''s next Multitool pin move (≥ 984ead5b), in the same commit (a run-time break otherwise).'
  timestamp: 2026-12-10T14:31:08.061296+00:00
- actor: claude-code
  id: 01m9g5vkgbb9m1z6zcwm4866dr
  text: 'Template key (sent to skills-9c): `tools.ask`, a boolean (the same form as tools.git/tools.kanban), true when the session has a person, false in a headless session. Add it to the groups map of ToolCatalog''s template tools (ToolCatalog.swift ~1451) in the same commit that mounts withAsk(AskTool()).'
  timestamp: 2026-12-10T14:31:30.059118+00:00
- actor: claude-code
  id: 01m9g5w01pgq9973d0gh9t2790
  text: 'CORRECTION of the comment above: the template key is `tools.ask.enabled` (ToolCatalog.swift:1391 wraps each group as `{enabled: Bool}`); the shape does not change. Add "ask" to the groups map (true when the session has a person, false headless).'
  timestamp: 2026-12-10T14:31:42.902799+00:00
- actor: claude-code
  id: 01m9gjtwb73thx50cjn16qcnnx
  text: 'Lane AK (branch lane/ask from origin/watcher/one; lane/pins not pushed yet, so the worktree Package.resolved pins ONLY Multitool main 93c440b4a1a4aaf0154e353e84ea27761be28f03). Work: ToolCatalog.makeAskTool(context:) gives AskTool() unless userPresence == .headless; makeRegistry(groupContext:) makes it once, mounts withAsk(ask) after the session operation tools, adds it to the rule-gate operation lookup (else the inner-call gate fails closed on tools.ask.*), and BuiltRegistry.askTool carries the same instance to makeStandaloneTools (last direct tool). ConfiguredTemplateGroups gets userPresence: groups["ask"] = presence != headless (skillsTemplateContext and runTemplateContext take userPresence; callers pass context.userPresence). "ask" is in reservedMCPServerNames. README tools table has an `ask` row. ScriptedElicitation and the elicit( tests are NOT changed (pin lane). Tests: ToolCatalogTests (surface + registry with a person / headless, skill template tools.ask.enabled, run template), AskToolMountTests (model ask({op:"confirm"}) reaches the person; model gets {action:"accept",content:true,reason:null}; client with no elicitation -> no ask tool), MountOrder gets "ask", MCPServerRegistryMountTests reserved name "ask".'
  timestamp: 2026-12-10T18:18:17.831475+00:00
- actor: claude-code
  id: 01m9gn08wmygxm3t0veeyvnqn0
  text: |-
    ### implement — stuck
    - evidence: lane/ask is pushed at 3d2886e065240cdb73c0e5c9d51c16471839433c. It is marked "needs lane/pins; not run yet". It changes 10 files: README.md, ToolCatalog.swift, AgentsComposition.swift, SessionSetup.swift, AskToolMountTests.swift (new), ToolCatalogTests.swift, MCPServerRegistryMountTests.swift, SessionAgentToolsTests.swift, ToolModeTests.swift and Support/MountOrder.swift.
    - No test ran. Run 1 did not build: Multitool main 93c440b4 needs `SearchQuery.syntaxText`, which is in MetadataRegistry main c3172f0b. Run 2 did not build: Multitool needs `SchemaOnlyGraphQLEndpoint`, which is in Extras main 58b522a7. Extras 58b522a7 also brings the working-directory break, which only lane/pins fixes. On the lead's order I stopped run 3 by its task id.
    - next: rebase onto lane/pins when the lead tells me. Then do the one filtered run: AskToolMountTests|MCPServerRegistryMountTests|AgentsToolTests|SessionAgentToolsTests|ToolCatalogTests|Template.
  timestamp: 2026-12-10T18:56:11.668459+00:00
- actor: claude-code
  id: 01m9gqfc5hjeazb7w0mgnpz3ay
  text: |-
    ### implement — stuck
    - evidence: lane/ask is at 6cf02c3bc77afae6fabd4828280177761eaa5005, a second commit after 3d2886e0, and is not run. The lead's items are in it. ScriptedElicitation now asks with tools.ask.text, or tools.ask.form for a question with a schema, and its guard reads `typeof tools.ask?.text`. The five test snippets that called elicit("...") now call tools.ask.text({ message }). ElicitationWait.firstChildHoldingAQuestion(of:) gives the wait of ChildElicitationTests.startAskingRun a second end, so a question that does not come fails and the test does not hang.
    - next: rebase onto lane/pins when the lead tells me. Then do the one run with the filter 'AskToolMountTests|MCPServerRegistryMountTests|AgentsToolTests|SessionAgentToolsTests|ToolCatalogTests|Template|ChildElicitationTests|Elicitation'.
  timestamp: 2026-12-10T19:39:23.697514+00:00
- actor: wballard
  id: 01m9n25avag89thdyhcfg58583
  text: The ask tool mounts only when a person is present; snippets use tools.ask.<op>; template flag tools.ask.enabled. Commits 3d2886e0 and 6cf02c3b; tests AskToolMountTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:06.730872+00:00
position_column: done
position_ordinal: ffffffffdb80
title: 'The `ask` tool: mount Multitool''s AskTool only when a user is present; elicit(...) → tools.ask.<op>(...)'
---
USER DECISION (2026-12-08): a model gets a top-level ASK tool: noun tool `ask`, ops `text`, `number`, `confirm`, `choose`, `choose many`, `form`; tool only; found by search; NOT mounted when no user is present. Each op is a direct call, `tools.ask.<op>(…)` in a snippet, and a searchTools entry; same engine as `ToolContext.elicit`; result `{ action, content, reason }`. The sandbox global `elicit` and its dotted helpers GO (a corrective names `tools.ask`).
Host work (Multitool, corrected): Multitool ships `AskTool` and `MultiTool.Builder.withAsk(_:)`. Our `ToolCatalog.makeRegistry(context:)` calls `withAsk(...)` only when `context.userPresence != .headless`, and gives the same instance as the direct `ask` tool. The relay stays (ElicitationRelay); the mount is the one mount. Change each doc, skill text or test of ours that writes `elicit(...)` in a snippet to `tools.ask.<op>(...)`. Template flag `tools.ask.enabled` (flag rule of TS10 ^v49kqhc).
Waits for Multitool's id and exact lines. No work before lane H is merged. #tool-surface #elicitation
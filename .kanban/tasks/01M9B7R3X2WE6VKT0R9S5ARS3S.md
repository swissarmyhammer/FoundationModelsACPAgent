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
position_column: todo
position_ordinal: dd80
title: 'The `ask` tool: mount Multitool''s AskTool only when a user is present; elicit(...) → tools.ask.<op>(...)'
---
USER DECISION (2026-12-08): a model gets a top-level ASK tool: noun tool `ask`, ops `text`, `number`, `confirm`, `choose`, `choose many`, `form`; tool only; found by search; NOT mounted when no user is present. Each op is a direct call, `tools.ask.<op>(…)` in a snippet, and a searchTools entry; same engine as `ToolContext.elicit`; result `{ action, content, reason }`. The sandbox global `elicit` and its dotted helpers GO (a corrective names `tools.ask`).
Host work (Multitool, corrected): Multitool ships `AskTool` and `MultiTool.Builder.withAsk(_:)`. Our `ToolCatalog.makeRegistry(context:)` calls `withAsk(...)` only when `context.userPresence != .headless`, and gives the same instance as the direct `ask` tool. The relay stays (ElicitationRelay); the mount is the one mount. Change each doc, skill text or test of ours that writes `elicit(...)` in a snippet to `tools.ask.<op>(...)`. Template flag `tools.ask.enabled` (flag rule of TS10 ^v49kqhc).
Waits for Multitool's id and exact lines. No work before lane H is merged. #tool-surface #elicitation
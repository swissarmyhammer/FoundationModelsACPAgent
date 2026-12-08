---
assignees:
- claude-code
position_column: todo
position_ordinal: dd80
title: 'The `ask` tool: mount Multitool''s AskTool only when a user is present; elicit(...) → tools.ask.<op>(...)'
---
USER DECISION (2026-12-08): a model gets a top-level ASK tool: noun tool `ask`, ops `text`, `number`, `confirm`, `choose`, `choose many`, `form`; tool only; found by search; NOT mounted when no user is present. Each op is a direct call, `tools.ask.<op>(…)` in a snippet, and a searchTools entry; same engine as `ToolContext.elicit`; result `{ action, content, reason }`. The sandbox global `elicit` and its dotted helpers GO (a corrective names `tools.ask`).
Host work (Multitool, corrected): Multitool ships `AskTool` and `MultiTool.Builder.withAsk(_:)`. Our `ToolCatalog.makeRegistry(context:)` calls `withAsk(...)` only when `context.userPresence != .headless`, and gives the same instance as the direct `ask` tool. The relay stays (ElicitationRelay); the mount is the one mount. Change each doc, skill text or test of ours that writes `elicit(...)` in a snippet to `tools.ask.<op>(...)`. Template flag `tools.ask.enabled` (flag rule of TS10 ^v49kqhc).
Waits for Multitool's id and exact lines. No work before lane H is merged. #tool-surface #elicitation
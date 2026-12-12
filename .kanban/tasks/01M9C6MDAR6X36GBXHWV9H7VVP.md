---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffff9280
title: A stub model source gives the "no match" rule judge in the library (app UI launches with no TestSupport)
---
From TestudoApp (2026-12-08): the app's STUB-model UI launches (UI-test and screenshot app processes, not tests) cannot link FoundationModelsACPAgentTestSupport, so their judge is the stub model, and each unmarked mutation is REFUSED there (`checkFailed`). The coordinator agrees.
FIX: move the "no match" judge into the main library (internal type, e.g. `StubRuleJudgeModel`; keep `NoMatchRuleJudgeModel` in TestSupport as a thin public name over it, or make TestSupport use the library type: shared code, no copy), and make `ComposedAgent.compose` (and the agent's own judge choice) use it WHEN the model source is the stub. Only then: a real model source keeps the flash slot, and a test of the rules keeps `ruleJudgeModel:`.
SAFETY: the stub source must not be reachable in a person's normal launch (name how the stub source is chosen: an environment value or a launch argument of the UI tests); write that in the doc comment. Test: a stub-source composition allows a person's setting edit with an unmarked field (0 refusals), a real source with no flash model still denies with `checkFailed`.
Base: main after lane K's merge (first commit of the next work, before hc9q8th). #rules #app
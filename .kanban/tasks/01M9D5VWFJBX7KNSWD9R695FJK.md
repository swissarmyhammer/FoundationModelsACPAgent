---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffffa280
title: NoMatchRuleJudgeModel moves to a test-support product that a Release app does not link
---
Coordinator (2026-12-09), from TestudoApp's security card (merged, its 48be6350): `NoMatchRuleJudgeModel` is public in our main library (since v9h7vvp), so the type is in each Release binary. Move it to a separate test-support PRODUCT (a library product that only test targets and an app's UI-test target link, e.g. `FoundationModelsACPAgentTestJudge`), not the main library; `composeStubAgent` and our tests use it from there. TestudoApp's check script then fails a Release build that holds the symbol. Test: the main library target has no `NoMatchRuleJudgeModel` (a build-graph check or a symbol check in a test script), and the stub composition still gets it by default. After lane z45pcx5. #security
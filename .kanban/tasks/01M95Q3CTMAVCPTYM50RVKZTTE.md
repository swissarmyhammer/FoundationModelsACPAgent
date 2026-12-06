---
assignees:
- claude-code
position_column: todo
position_ordinal: '8280'
title: The rule denial relay fills checkId from the RuleCheckRecord id (rest of ^f5wavj1)
---
## Why
^f5wavj1 (526b335b) relays `SessionEvent.ruleDenied` to the client with `SAH.RuleDenial` in `_meta["sah/ruleDenial"]` (`Sources/FoundationModelsACPAgent/Agent/RuleDenialMeta.swift`). The check id is not in the relay yet, because the upstream fields are not on main. Testudo APP-11 (^2d513jz) needs it later; it is not current for Testudo (testudoapp-d2, 2026-12-05).

## Upstream (blockers)
- FoundationModelsACP ^5efaf1t: `SAH.RuleDenial.checkId: String?`. Not started.
- FoundationModelsRules RULES-21 (ad12e59): the verdict and the denial carry the id of their check record. On main.
- FoundationModelsExtras: `OperationRuleDenial` carries the check id. Not on main.

## Change
- [ ] Fill `SAH.RuleDenial.checkId` from the check id of `OperationRuleDenial` in `RuleDenialMeta.swift`.
- [ ] Unit tests: `checkId` is present when the event has it and absent when not.
- [ ] Resolve the family pins to the mains that carry the fields.
- [ ] `swift build --build-tests` has zero warnings. The full `swift test` is green.
---
assignees:
- claude-code
position_column: todo
position_ordinal: d280
title: 'TS9: the rule gate reads the group path (groupPath, parentOnly)'
---
Part of ^xbwvetq. Needs step 1 (`GraphQLFieldWork.groupPath`, `GraphQLFieldMark.parentOnly`) and step 2 (the pre-pass). `RuleGateFieldCheck` and the tunnel's `passGate` give Rules the action with the group path (for example `mutation.profiles.update`), so a rule hint can still match. The kanban exception of `gateViewer` (no marks → no external rule) becomes per group. RuleGateTests get a case for a nested field. A rule denial says the rule name and its reason (Rules' task). #tool-surface #security
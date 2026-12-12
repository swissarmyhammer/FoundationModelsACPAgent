---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv9st3j8gy75gc52x2jz61
  text: 'TRIAGE 2026-12-10: BLOCKED ON Extras `GraphQLFieldWork.groupPath` (not on Extras origin/main: GraphQLFieldWork has tool/op/facts/isReadOnly/appParameters, no groupPath; `parentOnly` is there) and on the one endpoint TS4 ^s7rg5cv (step 5) for the per-group `gateViewer` (GraphQLTunnel.swift:167 on main still has the kanban exception). Ask the coordinator whether the declared-operation gate of ^014r33j (on main 73b4dd8d) already replaces the group-path hint match; if so this card is STALE.'
  timestamp: 2026-12-10T11:27:00.931071+00:00
- actor: wballard
  id: 01m9n278ntkxzr07mfta9chm6c
  text: The rule gate reads the group path of each marked field. Commits 42fed96c and 015f7c34; test RuleGateShortFormTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:10.042296+00:00
position_column: done
position_ordinal: fffffffff380
title: 'TS9: the rule gate reads the group path (groupPath, parentOnly)'
---
Part of ^xbwvetq. Needs step 1 (`GraphQLFieldWork.groupPath`, `GraphQLFieldMark.parentOnly`) and step 2 (the pre-pass). `RuleGateFieldCheck` and the tunnel's `passGate` give Rules the action with the group path (for example `mutation.profiles.update`), so a rule hint can still match. The kanban exception of `gateViewer` (no marks → no external rule) becomes per group. RuleGateTests get a case for a nested field. A rule denial says the rule name and its reason (Rules' task). #tool-surface #security
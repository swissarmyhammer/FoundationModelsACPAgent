---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9efezcz04p3hdpr0hq63x6j
  text: 'Rules merged: main be38f1a (629 tests pass on Extras main d694dea). Handed to the watcher/one move to the newest mains.'
  timestamp: 2026-12-09T22:40:53.151789+00:00
- actor: claude-code
  id: 01m9fv8bhqejyptd9vyepzgk2w
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — 44ead24d, the joined set on the newest mains, passes `audit: .lifetimeOfChecker` at AgentRules.swift:105 (makeRuleChecker) and at GraphQLGroupsDoctor.swift:161. It is on origin/watcher/one only.'
  timestamp: 2026-12-10T11:26:13.559341+00:00
- actor: wballard
  id: 01m9n27p7jdabd0q28dzs56888
  text: 'RuleChecker gets audit: .lifetimeOfChecker. Commit 44ead24d. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.'
  timestamp: 2026-12-12T12:04:23.922449+00:00
position_column: done
position_ordinal: fffffffff980
title: 'Rules audit-in-checker: pass the required audit retention to RuleChecker'
---
Rules `audit-in-checker` (head be38f1a, on Rules main 8f096be; main id follows from Rules): `RuleChecker(judge:embedder:home:)` takes a REQUIRED `audit: RuleAuditRetention` (`.lifetimeOfChecker`, or `.newest(n)` with a count whose source is stated). Our call: AgentRules.makeRuleChecker (the one checker of the agent). The checker keeps the audit records; the endpoint's `checks` and `check(id:)` read them with the same result shape. Do at the next Rules pin move (with the watcher/one move to the newest mains). Choice: `.lifetimeOfChecker` unless a named source gives a count (no limit with no source).
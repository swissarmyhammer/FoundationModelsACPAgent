---
assignees:
- claude-code
comments:
- actor: wballard
  id: 01m9n2qga2k99dearj1yc56tfn
  text: 'lane lifecycle: started (worktree FoundationModelsACPAgent-lifecycle, from origin/main 7fc77ca7). Order: m1wzv1c, 1xa46ze, fx2rjdq, b4zf9hh, ex3dcwd, mmvyrnk.'
  timestamp: 2026-12-12T12:13:02.146895+00:00
position_column: todo
position_ordinal: ffa880
title: An agent that was shut down refuses a new or resumed session
---
Found by lane O (card 30w4z4s). After `shutdown()`, the agent stops its rule watching (`processRuleGate.book` and `ruleRegistry`). If a host then creates or resumes a session on that agent, a deny rule added later is NOT seen: the rule gate works from a stale book. `shutdown()` is documented as the end of the process, but nothing enforces it.
Work: after `shutdown()` starts, `newSession`, `resumeSession`, `loadSession`, fork and nested registration are refused with one coded error. This also closes the LOW finding of card b4zf9hh (a session registered during a shutdown is not marked interrupted): one "shutting down" flag that registerSession reads.
Tests: each of those calls after `shutdown()` gives the coded error; a registration during a held shutdown is refused. #security
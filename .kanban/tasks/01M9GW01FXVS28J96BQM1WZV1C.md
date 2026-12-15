---
assignees:
- claude-code
comments:
- actor: wballard
  id: 01m9n2qga2k99dearj1yc56tfn
  text: 'lane lifecycle: started (worktree FoundationModelsACPAgent-lifecycle, from origin/main 7fc77ca7). Order: m1wzv1c, 1xa46ze, fx2rjdq, b4zf9hh, ex3dcwd, mmvyrnk.'
  timestamp: 2026-12-12T12:13:02.146895+00:00
- actor: claude-code
  id: 01m9n6zr94myjjewzdwwy87e5g
  text: 'LANDED on main a0ef3e42 (lane lifecycle). One flag isShuttingDown, set at the first step of shutdown() and shutdownAfterConnectionTeardown(), before any suspension. session/new, session/resume and session/fork (after the initialize check) and registerSession (so also nested registration, root launches and schedule firings) refuse with the coded internal error AGENT_SHUT_DOWN (data.code, data.operation). registerSession checks the flag in the same actor step as the table entry, so no session registers after the pause marked the open sessions: this closes finding 1 of ^b4zf9hh. A refused root mount closes the Router session and the surface of its composition (activateSession). There is no session/load in this agent: loadSessionContext is a helper, not a method. Tests (AgentShutDownRefusalTests, 6, green before and after the rebases): a new session, a resume and a fork after shutdown(); the kind of the error; a nested registration during a HELD shutdown (hold at the teardown of one of two roots); a session/new that passed its entry check and registers after the shutdown started (follow gate). Red run first: the 6 failed for the right reason.'
  timestamp: 2026-12-12T13:27:26.756735+00:00
position_column: done
position_ordinal: ffffffffffa180
title: An agent that was shut down refuses a new or resumed session
---
Found by lane O (card 30w4z4s). After `shutdown()`, the agent stops its rule watching (`processRuleGate.book` and `ruleRegistry`). If a host then creates or resumes a session on that agent, a deny rule added later is NOT seen: the rule gate works from a stale book. `shutdown()` is documented as the end of the process, but nothing enforces it.
Work: after `shutdown()` starts, `newSession`, `resumeSession`, `loadSession`, fork and nested registration are refused with one coded error. This also closes the LOW finding of card b4zf9hh (a session registered during a shutdown is not marked interrupted): one "shutting down" flag that registerSession reads.
Tests: each of those calls after `shutdown()` gives the coded error; a registration during a held shutdown is refused. #security
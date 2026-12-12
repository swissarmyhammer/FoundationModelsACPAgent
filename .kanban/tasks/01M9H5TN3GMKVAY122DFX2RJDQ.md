---
assignees:
- claude-code
comments:
- actor: wballard
  id: 01m9n2qk1385k6dtp91x23erkx
  text: 'lane lifecycle: started (worktree FoundationModelsACPAgent-lifecycle, from origin/main 7fc77ca7). Order: m1wzv1c, 1xa46ze, fx2rjdq, b4zf9hh, ex3dcwd, mmvyrnk.'
  timestamp: 2026-12-12T12:13:04.931192+00:00
position_column: todo
position_ordinal: ffb380
title: The shutdown of the agent can return while a session/close still ends the surface of its session
---
Found during ^h3netq2, by reading only (no test shows it).

`tearDownSession` (`Agent/SessionLifecycle.swift`) calls `markSessionClosed` BEFORE it awaits `releaseSessionLevel`, `mcpConnections.detach` and `entry.surface.shutdown()`. `closeSessions` skips each entry with `isClosed`. Thus `shutdown()` that runs while a `session/close` is in that part skips the session, and can return while the watches of its surface still run.

## Acceptance Criteria
- [ ] `shutdown()` returns only after each teardown that runs has ended.

## Tests
- [ ] A gate holds the surface shutdown of a `session/close`; `shutdown()` does not return before the gate opens (no sleep, no time limit). #bug
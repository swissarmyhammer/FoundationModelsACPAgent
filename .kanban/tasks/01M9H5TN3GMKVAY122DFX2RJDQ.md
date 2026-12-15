---
assignees:
- claude-code
comments:
- actor: wballard
  id: 01m9n2qk1385k6dtp91x23erkx
  text: 'lane lifecycle: started (worktree FoundationModelsACPAgent-lifecycle, from origin/main 7fc77ca7). Order: m1wzv1c, 1xa46ze, fx2rjdq, b4zf9hh, ex3dcwd, mmvyrnk.'
  timestamp: 2026-12-12T12:13:04.931192+00:00
- actor: claude-code
  id: 01m9n6zwe3zpeb4tz06jbs6x3e
  text: 'LANDED on main 7cd53d7c (lane lifecycle). SessionTeardowns (Mutex + KeyedWaiters, as ConnectionTeardowns) says which teardown runs. tearDownSession begins one, and a second caller (the shutdown, a second close, a resume of the same id) joins: it waits for the end or for its own cancel. closeSessions selects an entry that is closed but whose teardown still runs, so shutdown() no longer skips a session that a session/close still tears down. Gate tests (SessionTeardownJoinTests, no clock): a mount of a tool factory holds the end of the surface of a session/close; shutdown() joins (first of two events: the join gate, or the end of shutdown, so a product that does not join fails and does not hang); a second close joins and the surface ends one time. Red run first: both failed for the right reason.'
  timestamp: 2026-12-12T13:27:31.011399+00:00
position_column: done
position_ordinal: ffffffffffa380
title: The shutdown of the agent can return while a session/close still ends the surface of its session
---
Found during ^h3netq2, by reading only (no test shows it).

`tearDownSession` (`Agent/SessionLifecycle.swift`) calls `markSessionClosed` BEFORE it awaits `releaseSessionLevel`, `mcpConnections.detach` and `entry.surface.shutdown()`. `closeSessions` skips each entry with `isClosed`. Thus `shutdown()` that runs while a `session/close` is in that part skips the session, and can return while the watches of its surface still run.

## Acceptance Criteria
- [ ] `shutdown()` returns only after each teardown that runs has ended.

## Tests
- [ ] A gate holds the surface shutdown of a `session/close`; `shutdown()` does not return before the gate opens (no sleep, no time limit). #bug
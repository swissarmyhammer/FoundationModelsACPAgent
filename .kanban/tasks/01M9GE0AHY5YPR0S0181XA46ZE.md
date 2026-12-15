---
assignees:
- claude-code
comments:
- actor: wballard
  id: 01m9n2qhn4en1tedce5hw3tjed
  text: 'lane lifecycle: started (worktree FoundationModelsACPAgent-lifecycle, from origin/main 7fc77ca7). Order: m1wzv1c, 1xa46ze, fx2rjdq, b4zf9hh, ex3dcwd, mmvyrnk.'
  timestamp: 2026-12-12T12:13:03.524238+00:00
- actor: claude-code
  id: 01m9n6ztn8qbp6aey4h9gfwpyq
  text: 'LANDED on main 7cd53d7c (lane lifecycle). tearDownSession removes the entry of a root session at its end, after writeHistory; a nested session still leaves with retireSession. A second session/close, setSessionConfigOption, prompt and fork of an id with no entry read the store (ClosedSessionStore.isClosedInStore: the folder is recorded, no Router session of it is live, not in the Trash, not a subagent; no list of ids). A resume of the id loads the session from the store; tearDownSession now returns the history as the teardown left it, and restoreColdRoot waits for a close of the same id that still runs, so the end of that close cannot remove the entry of the resumed session. Tests: ClosedSessionTableTests (N=3 open and close leaves the table at its start; second close answers {}; unknown id still unknownSession; config option and prompt on a closed id give closedSession; resume loads from the store). Updated to read the store or the file, not the table: SessionLifecycleTests, OrderlyShutdownTests, SubagentCompactingParentTests, SubagentHeldRootTests, RunCommandTests, DiscardedPromptTests, ConfigOptionsTests. Behavior change: a fork of a CLOSED source session now gives closedSession (before it worked by accident through the closed entry; no test and no README line named it). Found on the way: ^5MKQMYM (the connection table keeps the owner and starter rows of each closed session).'
  timestamp: 2026-12-12T13:27:29.192437+00:00
- actor: claude-code
  id: 01m9n70krqt3whvt6dej1t9b6v
  text: 'Correction: the card for the connection table rows that I found on the way is ^cds52e0 (not ^5MKQMYM).'
  timestamp: 2026-12-12T13:27:54.903964+00:00
position_column: done
position_ordinal: ffffffffffa280
title: A closed root session leaves no entry in the agent's session table
---
Found by lane W (card y022hpv). The agent keeps the entry of each CLOSED root session in `sessions` for its whole life. Since lane W's fix the entry has no tools, but the table still grows by one entry for each root session that closes and is never resumed. In an app that runs for days, that is a growth with no end.
What reads a closed entry (lane W, by reading):
- (1) a second `session/close` answers `{}` (idempotent close);
- (2) `setSessionConfigOption` answers `closedSession`, not `unknownSession` (ConfigOptions.swift ~277);
- (3) a resume of the same id removes it (`SessionResume.releaseReplacedSession`);
- (4) `writeHistory(of:)` reads it at the end of the same teardown;
- (5)-(6) idempotence guards and `!isClosed` filters, which only refuse;
- (7) tests: OrderlyShutdownTests and SubagentCompactingParentTests.
Work:
- Remove the entry at the end of the teardown, after the history is written.
- Answer (1) and (2) from the SESSION STORE on disk (the session's folder exists and its history is closed), not from memory. So there is no second in-memory list of closed ids that grows (a list of ids also grows with no end).
- Keep (3): a resume of a closed id loads it from the store, as it does now.
- Update the two test suites to read the store, not the table.
- A test: open and close N root sessions; the table's count goes back to its start; a second close answers `{}`; a config option on a closed id answers `closedSession`.
Do it after the joined set merges.
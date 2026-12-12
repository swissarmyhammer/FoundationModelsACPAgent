---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9edkqy4mhzv0kg4xtxg7mk7
  text: 'Router ^m2ct0yt MERGED: Router main 875bb55b (b66725c3 + 875bb55b). Code `SESSION_HELD_BY_ANOTHER_DIRECTORY`, person message "This session is already open in this app. Close it where it is open, then try again." The model slot switch restore and a Put Back restore in one process do not meet it (Router tests). Move the Router pin to ≥ 875bb55b with the shared release helper. NOTE: the joined watcher+strict branch pins Router 8a26e1e5: check whether 875bb55b is after it; if so, take this card in the joined branch (its restart tests would then break there).'
  timestamp: 2026-12-09T22:08:32.196936+00:00
- actor: claude-code
  id: 01m9fv88tx14jhhgxbzhkhb041
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — ed30524b "a restart test releases the sessions of the first agent before the second agent restores them (^8q3chn7)". It uses one shared helper, RouterRelease.releaseLiveSessions (used in ResumeNestedSessionsTests.swift:142, DirectoryMessageReplayTests.swift:150, PausedChildTreeFixture.swift:158). It is on origin/watcher/one only.'
  timestamp: 2026-12-10T11:26:10.781793+00:00
- actor: wballard
  id: 01m9n24f1sy9rrtwngr1tjpjk3
  text: A restart test releases the first agent's sessions before the second agent restores them, through one shared helper RouterRelease.releaseLiveSessions (ed30524b). Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:02:38.265587+00:00
position_column: done
position_ordinal: ffffffffd980
title: 'Router''s one-root-one-directory rule: our restart tests must release the first router''s sessions'
---
From Router (2026-12-09), its card ^m2ct0yt, branch `one-root-one-directory` (head b66725c3, one more commit to come): NEW RULE: on one recording root, ONE live directory at a time holds a session id; a registration or restore through a SECOND router/directory on the SAME recordings folder while the first still holds the id (a live session, a restore reservation, an unfinished close) throws `RouterSessionDirectoryError.heldByAnotherDirectory`, code `SESSION_HELD_BY_ANOTHER_DIRECTORY`. Product: one recording router per process (not affected; check our product too: any second router on the same root, e.g. the CLI or a doctor path). TESTS: each place that makes a second `Router(` / `makeLiveRouter` / `EchoModel.makeRouter` / a second agent with the SAME `recordingsDir` while the first's sessions can be live (restore, resume, restart tests: HotResumeTests, ResumeNestedSessionsTests, RestoredRunStateTests, SessionTranscriptExportTests' closed-fork test, SessionImport, and more: grep) must first suspend and unregister the first router's live sessions (Router's pattern `RouterTestFixtures.releaseLiveSessions(of:)`; ONE shared helper in our test support, no copies). Take it at our Router pin that holds m2ct0yt. #tests
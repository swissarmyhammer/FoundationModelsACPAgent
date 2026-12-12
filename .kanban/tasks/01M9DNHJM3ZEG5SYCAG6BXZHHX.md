---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv7q6mxb3mb7b7h8xjkewc
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — 4d0364e1 "each test ends with no folder of its own still watched" and c870de0b "the end check of a test waits for the late skills watches" (^6bxzhhx) are on origin/watcher/one only.'
  timestamp: 2026-12-10T11:25:52.724750+00:00
- actor: wballard
  id: 01m9n26weyb0qpv951f7rhypz0
  text: Each test ends what it opens and the end check fails a test that leaves a folder watched. Commits 4d0364e1 and c870de0b (HarnessCleanup). Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:57.534931+00:00
position_column: done
position_ordinal: ffffffffee80
title: About 95 tests leave one session open at their end (its rules and skills folders stay watched)
---
Found in lane z45pcx5's census (2026-12-09, FolderWatch 3256d473, filter Kanban|Session): at the end of the run 294 folders stay watched: 94 `<cwd>/.agents/rules`, 94 `<cwd>/.skills`, 77 `<user>/skills`, 12 `Rules`, 11 `synced/skills`, 6 other. They come from about 95 tests that each leave ONE session (and its harness) open: StubAgent-home 19, then many suites with 2 each (AcpCommandTests, AgentConflictVersionSourceTests, AgentEnvironmentTests ×3, AgentsToolTests, CancellationTests, …). The product's close path releases both (rule books since b977e7a8, skills before). WORK: each such test ends what it opens, with the shared end-after-the-test helper of 57d392ed (no copies); a census test or a check at the end of a suite that the host watcher's `states.count` is back to its base, so a new leak fails a test. #tests
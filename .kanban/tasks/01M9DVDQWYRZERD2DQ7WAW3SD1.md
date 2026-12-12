---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv7xpk5tkmqesye5qwnaqd
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — d216e335 "the trait of a test ends the writer of each named pipe at the end of the test (^waw3sd1)" is on origin/watcher/one only.'
  timestamp: 2026-12-10T11:25:59.379418+00:00
- actor: wballard
  id: 01m9n239dcr96mwahd9b57n4ym
  text: The ClosesHarnesses trait ends the writer of each named pipe at the end of the test, so a cat reader always ends (d216e335). Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:01:59.724684+00:00
position_column: done
position_ordinal: ffffffffcc80
title: The named-pipe fixtures leave a `cat release.fifo` reader running when a test never writes the pipe
---
Found in lane z45pcx5 (2026-12-09): several suites read a fifo fixture with a shell `cat release.fifo` (MailDeliveryPauseFixture, RestoreChatTemplateTests, PromptFollowUpTests, CancellationTests, NamedPipeTests). When a test never writes the pipe (a failure, or a path that does not release it), the reader child stays and can hold a test process (one run held a shared local build slot for 39 minutes). WORK: one shared fixture helper (no copies) owns the writer side and, at the end of each test on every path, opens and closes the writer (or ends the reader child), so the reader always ends; a test that a fixture whose test never writes leaves no `cat` child. No sleep, no time limit. #tests
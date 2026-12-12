---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9bngmk58n61s2ytqt4r9k3e
  text: 'HELP CARD (self-contained). FILES: tests only: the suites that read all sessions with one large page (grep Tests for `wideLimit`, `limit: 1_000`, `limit: 50`, `limit: fileCount`; for example the external session index and importer suites); no Sources change. ACCEPTANCE: no test uses a page size that comes from the fixture size; each such read walks the cursor with the derived bound ceil(count / page size) + 1 (as `SessionListTests.maximumWalkPages` and `ExternalSessionIndexPageTests`); the touched suites pass filtered on the remote Mac. Base: origin/main; branch `help/vzjbag2`.'
  timestamp: 2026-12-08T20:28:55.781166+00:00
position_column: done
position_ordinal: ffffffff8f80
title: Tests that read all sessions with one large page use cursor walks (no made-up limits)
---
From lane J (^0xrs2jj, 2026-12-08): some tests read every session with one large page: `wideLimit = 1_000` and `50`, and `limit: fileCount`. These limits come from the fixture size, not from a source. Change them to cursor walks with the derived bound ceil(count / page size) + 1 (as `SessionListTests.maximumWalkPages` and `ExternalSessionIndexPageTests` now do). Lane J design notes, accepted: (1) no check of an unknown header preset name in this package (AgentViewKit resolves it); (2) the external page id is the path relative to the source root (if a third source can collide, use `summary.fileKey` text); (3) a cursor holds the folder as the caller wrote it (another spelling gives INVALID_CURSOR). #no-made-up-limits #tests
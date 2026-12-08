---
assignees:
- claude-code
position_column: todo
position_ordinal: e080
title: Tests that read all sessions with one large page use cursor walks (no made-up limits)
---
From lane J (^0xrs2jj, 2026-12-08): some tests read every session with one large page: `wideLimit = 1_000` and `50`, and `limit: fileCount`. These limits come from the fixture size, not from a source. Change them to cursor walks with the derived bound ceil(count / page size) + 1 (as `SessionListTests.maximumWalkPages` and `ExternalSessionIndexPageTests` now do). Lane J design notes, accepted: (1) no check of an unknown header preset name in this package (AgentViewKit resolves it); (2) the external page id is the path relative to the source root (if a third source can collide, use `summary.fileKey` text); (3) a cursor holds the folder as the caller wrote it (another spelling gives INVALID_CURSOR). #no-made-up-limits #tests
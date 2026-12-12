---
position_column: todo
position_ordinal: ffba80
title: Tests that poll with a sleep, and waitUntilExit in EditorLauncher
---
Found 2026-12-10, not changed:
1. SubagentAnnouncerTests.swift trackedRunCountAfterSettling polls with a sleep and a 5 s limit; aStoppedAnnouncerDeliversNoQueuedReport polls with a sleep. Both break the no-sleep rule: wait for an event.
2. Sources/acp-agent/EditorLauncher.swift calls Process.waitUntilExit() (product code). A test hung for ever in waitUntilExit on a cooperative thread. Check whether async code calls it; if so, await the termination handler (ProcessExitEvent in the test support is the pattern).
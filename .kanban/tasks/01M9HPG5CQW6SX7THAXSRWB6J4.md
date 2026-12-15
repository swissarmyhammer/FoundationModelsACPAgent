---
comments:
- actor: wballard
  id: 01m9n49a5m13vhvxh2j6wbzpx0
  text: 'Landed on main 24d7a9b6. (1) SubagentAnnouncerTests: trackedRunCountAfterSettling and aStoppedAnnouncerDeliversNoQueuedReport no longer poll or sleep: the first waits for the settlement of the run in the outlet (the announcer drops the state before it settles), the second waits on a WatchedValue that ends with the cancel of its task. (2) EditorLauncher.open is async and waits with the termination handler of the Process (no waitUntilExit); config edit is an AsyncParsableCommand; ConfigEditTests are async. Only tests called waitUntilExit on a cooperative thread; the CLI called it on the main thread.'
  timestamp: 2026-12-12T12:40:14.260098+00:00
position_column: done
position_ordinal: ffffffffff9280
title: Tests that poll with a sleep, and waitUntilExit in EditorLauncher
---
Found 2026-12-10, not changed:
1. SubagentAnnouncerTests.swift trackedRunCountAfterSettling polls with a sleep and a 5 s limit; aStoppedAnnouncerDeliversNoQueuedReport polls with a sleep. Both break the no-sleep rule: wait for an event.
2. Sources/acp-agent/EditorLauncher.swift calls Process.waitUntilExit() (product code). A test hung for ever in waitUntilExit on a cooperative thread. Check whether async code calls it; if so, await the termination handler (ProcessExitEvent in the test support is the pattern).
---
assignees:
- claude-code
comments:
- actor: wballard
  id: 01m9n49b3cyndrz8mfdwrwwh1t
  text: 'Landed on main 24d7a9b6. The pin FoundationModelsCodeContext 845c76f4 has an async FileEventSubscription.stop() (Watcher.swift), so CodeContext.stop() returns after the watch ended. Removed HarnessRegistry.expectLateWatchEnds() from TunnelRuleJudgeTests and ToolModeTests (the code-context suites; CodeContextEndpointTests and CatalogGroupCompositionTests never called it). ShutdownEndsTests keeps its call: that is a cancelled shutdown, a different cause. Filtered run green.'
  timestamp: 2026-12-12T12:40:15.212611+00:00
position_column: done
position_ordinal: ffffffffff9380
title: CodeContext.stop() returns before the folder watch of its root ends
---
Found by reading in ^tct4078. The fault is in the package FoundationModelsCodeContext, not in this repository. `FolderWatchSubscription.stop()` (Index/Watcher.swift) only cancels the delivery task, and that task calls `await watched.stop()` later. So `CodeContext.stop()` (and `release(root:)` of the manager) returns while the one folder watcher of the host still lists the root.

Seen: `TunnelRuleJudgeTests.aChangeOfTheCodeContextGoesToTheJudgeByItsFacts` (rebuildIndex case) recorded "The test left 1 folders watched" for its working folder, in one of two local filtered runs.

API that the package must give: `FileEventSubscription.stop()` is `async` and returns after the watch ended (cancel the delivery task, then await it), and `Watcher.stopAndWaitForFlush()` awaits it.

Until then, a test that opens a code context calls `HarnessRegistry.expectLateWatchEnds()`. Only TunnelRuleJudgeTests calls it now; the other suites with a code context (CodeContextEndpointTests, CatalogGroupCompositionTests) have the same window. Remove the call when the package waits. #bug
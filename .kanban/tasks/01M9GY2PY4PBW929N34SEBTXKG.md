---
assignees:
- claude-code
position_column: todo
position_ordinal: ffaf80
title: CodeContext.stop() returns before the folder watch of its root ends
---
Found by reading in ^tct4078. The fault is in the package FoundationModelsCodeContext, not in this repository. `FolderWatchSubscription.stop()` (Index/Watcher.swift) only cancels the delivery task, and that task calls `await watched.stop()` later. So `CodeContext.stop()` (and `release(root:)` of the manager) returns while the one folder watcher of the host still lists the root.

Seen: `TunnelRuleJudgeTests.aChangeOfTheCodeContextGoesToTheJudgeByItsFacts` (rebuildIndex case) recorded "The test left 1 folders watched" for its working folder, in one of two local filtered runs.

API that the package must give: `FileEventSubscription.stop()` is `async` and returns after the watch ended (cancel the delivery task, then await it), and `Watcher.stopAndWaitForFlush()` awaits it.

Until then, a test that opens a code context calls `HarnessRegistry.expectLateWatchEnds()`. Only TunnelRuleJudgeTests calls it now; the other suites with a code context (CodeContextEndpointTests, CatalogGroupCompositionTests) have the same window. Remove the call when the package waits. #bug
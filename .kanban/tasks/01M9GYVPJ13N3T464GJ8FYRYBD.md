---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gzm9e77yqa5hrfs08dewc3
  text: 'Fixed in commit 94b6fbe0 on watcher/one (work of ^tct4078): `ModelsGraphTests.graph` gives the endpoint a ProfileStore with no watch service, so only the disk poll and the settings store can log a change. theFitComesFromTheEstimate had the same cause: the red run showed two estimates for each profile. The three tests pass.'
  timestamp: 2026-12-10T22:01:53.351526+00:00
- actor: wballard
  id: 01m9n23795jgymn5xyasbnn3tt
  text: ModelsGraphTests now give the endpoint no profile file watch, so only the disk poll can log a change (94b6fbe0). Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:01:57.541686+00:00
position_column: done
position_ordinal: ffffffffcb80
title: 'ModelsGraphTests: the two disk-change tests take a PROFILE event of the file watch first'
---
`ModelsGraphTests.aModelOnDiskGivesADiskChange` and `aModelOfAnOtherProfileGivesADiskChangeWithNoSlot` read the FIRST event of the `changes` subscription and expect `reason: DISK`. They can get `reason: PROFILE`, all four slots, `appliesAt: NEXT_LAUNCH`: `ModelsGraphChangeFeed` (Sources/FoundationModelsACPAgent/Models/ModelsGraphChanges.swift) also logs a PROFILE change from its settings watch and its profile file watch, and a late file event of the fixture's own files can come before the disk poll.

Seen on base 6ad86a2d (before the tunnel work) and on head eac948f6: a filtered run of 7 tests fails both tests with 8 issues, on this Mac and on the remote Mac. They passed in a 28-test run on base. So the result depends on timing.

Fix with a gate on the event, never a sleep or a repeat run: for example give the file watch of the test no events (a seam as `GivenFolderEvents` of FolderWatch), so that only the disk poll can log a change.

`theFitComesFromTheEstimate` failed one time in a 731-test run (the estimator was called two times) and passes alone: a PROFILE change clears the fit cache, so it can have the same cause. Check it in the same work.
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gxrj2g96jkrwyqy811zaq8
  text: 'More base failures on watcher/one aa006409 (filtered run: 224 tests, 28 issues): ModelsGraphProfileFileTests — FIVE `deleteProfile` tests (aDeleteRemovesTheUserProfile, aDeleteWithNoFileIsRefused, aChildRunCannotDeleteAProfile, anExternalClientCannotDeleteAProfile, aUserDeviceCanDeleteAProfile); ModelsGraphTests — 8 "left 1 folders watched [profiles.store]", 5 in aModelOnDiskGivesADiskChange / aModelOfAnOtherProfileGivesADiskChangeWithNoSlot (check on m5u1: m3u1''s fseventsd is sick), 1 theFitComesFromTheEstimate; RulesEndpointTests — 6 "left 1 folders watched [package]". All must be green before the joined full run.'
  timestamp: 2026-12-10T21:29:16.112810+00:00
- actor: claude-code
  id: 01m9gy2zk228sbxrndfrvvtktp
  text: |-
    ### implement — changed
    - evidence: commit cf17d192 on lane/secret-redact (pushed).
    - deleteProfile: the 4 ModelsGraphProfileFileTests tests use removeProfile.
    - rollback test: runs as a person (PersonViewer.device). The refusal of a call with no caller did not change.
    - aRuleChangeOfAPersonGoesToNoJudge: a PRODUCT leak. The folder was <home>/Rules: RoutedACPAgent.shutdown() did not stop the rule watches. stopAgentWatches() now stops processRuleGate.book and ruleRegistry.
    - a second leak appeared in the first final run: aChangeOfTheCodeContextGoesToTheJudgeByItsFacts (rebuildIndex), the working folder. Cause: CodeContext.stop() returns before its folder watch ends (package fault, new card ^sebtxkg). The test now waits on the events of the folder watcher (HarnessRegistry.expectLateWatchEnds()).
    - aBoardChangeOfAPersonGoesToNoJudge and anExternalClientStillWritesToTheBoardOfItsSession, which the description also names, passed in each run here (before and after the change for the first). I did not see them fail, so I did not find their cause and did not prove that it is gone.
    - run: --filter 'SecretArgumentRedactionTests|RuleGate|ModelsGraphProfile|TunnelRuleJudge|aRollbackOfTheACPSession' : 122 tests in 10 suites passed.
    - next: /review
  timestamp: 2026-12-10T21:34:57.634613+00:00
- actor: claude-code
  id: 01m9gzm82pw41bjep6zgcefewt
  text: |-
    ### implement — changed
    - evidence: commit 94b6fbe0 on watcher/one (pushed). Pin move: foundationmodelskanban -> c74deeebb7103026d4f22d275080bf26798ce7d7 (scratchpad Package.resolved.pins has it). Files: ModelsGraphTests.swift, Support/ModelRun.swift, Catalog/LibraryContentCatalog.swift.
    - ModelsGraphTests (13 issues in the red run: 8 "folders watched [profiles.store]", 4 + 1 in the disk-change and fit tests): the test endpoint had a profile store with a real file watch. Fix: `ModelsGraphTests.graph` gives a ProfileStore with `watchService: nil` (^8fyrybd).
    - deleteProfile and RulesEndpointTests "[package]": no failure on this head (cf17d192 had them).
    - run: --filter 'ModelsGraph|RulesEndpoint|SessionToolFactory|SettingsGraph|TunnelRuleJudge' : 186 tests in 10 suites, 2 issues, both in SessionToolFactoryTests.theCloseOfASessionEndsTheWatchesOfItsBoard (^h3netq2, Kanban fix not published). It passed in the red run just before, so it is intermittent. No compiler warning of this package in the build.
    - the red run was by accident the first run: hang-watch.sh uses --skip-build, so it ran the binary from before the edits.
    - next: /review
  timestamp: 2026-12-10T22:01:51.958511+00:00
- actor: wballard
  id: 01m9n25h2h53n6tf3b6m6cp8yp
  text: The four base failures are fixed and shutdown stops the rule watches. Commits cf17d192, 94b6fbe0, 78915a3f. The Kanban board cases are card h3netq2 (done). Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:13.105206+00:00
position_column: done
position_ordinal: ffffffffde80
title: 'watcher/one 0840ebda has failing tests: deleteProfile, a rollback with no caller, a watched folder left'
---
Seen on the unchanged base origin/watcher/one 0840ebda with scratchpad Package.resolved.pins (local filtered run, 336 tests, 13 issues, 2026-12-10, lane S of ^ydpf5mm).
- `ModelsGraphProfileFileTests`: aDeleteRemovesTheUserProfile, aDeleteWithNoFileIsRefused, aChildRunCannotDeleteAProfile, aUserDeviceCanDeleteAProfile (and anExternalClientCannotDeleteAProfile, which lane S removes). The reply is GRAPHQL_VALIDATION_FAILED: `Mutation has no field "deleteProfile"`. The strict GraphQL commit 3229cf60 removed the field; the tests still call it.
- `HookCompositionTests.aRollbackOfTheACPSessionAfterASwitchActsAsTheRestoredSession`: "This change can't be made from here." The test runs a mutation with `viewer: nil` and no model run.
- `TunnelRuleJudgeTests` aRuleChangeOfAPersonGoesToNoJudge and aBoardChangeOfAPersonGoesToNoJudge, and `RuleGateTests.anExternalClientStillWritesToTheBoardOfItsSessionAndThePushIsStillDenied`: HarnessCleanup records "The test left 1 folders watched". #bug
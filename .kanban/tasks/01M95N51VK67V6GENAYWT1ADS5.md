---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m95ph41150gmtyp6911e0qer
  text: 'Timing test fault under load. Test: ShellCompositionTests.aScriptedToolPromptSendsNoPermissionRequest (Tests/FoundationModelsACPAgentTests/ShellCompositionTests.swift). In the full run (3154 tests, 171 s, other sessions kept the load high) the test ran 16.568 s and failed: prompt.txt did not exist after runPrompt returned (NSCocoaErrorDomain 260). Run alone (swift test --skip-build --filter ShellCompositionTests): 3 tests passed in 0.588 s. The test reads the file of the shell command right after the prompt ends, so the test does not wait for the command under load. Fix needs a wait on the signal that the shell command is done, not on a clock.'
  timestamp: 2026-12-06T12:51:13.569016+00:00
- actor: claude-code
  id: 01m95prs4v1nqac5v62qs78s41
  text: 'Fixed: ShellCompositionTests.aScriptedToolPromptSendsNoPermissionRequest. Cause: a runCode call goes to the background when its snippet takes longer than the settle period (6 s), so under load the prompt ended before the shell command ended and prompt.txt was not yet on disk. Fix: after runPrompt, the test waits on awaitIdle() of the routed session (the registry has no open lease, no clock). Full swift test --skip-build after the fix: 3154 tests, 342 suites, passed, 1 known issue (HarnessSmokeTests, existing). The other seven tests of this card are in other files and are not fixed here.'
  timestamp: 2026-12-06T12:55:24.571462+00:00
position_column: todo
position_ordinal: '8180'
title: Eight tests fail only in a full swift test run under a high machine load
---
## Problem
Found during ^npefbgv. Two full `swift test --skip-build` runs on main acfad1ed (load average 30 to 120 from other sessions) ended with different failures. Each failing test passes when it runs alone.

Run 1 (330 s): aScriptedToolPromptSendsNoPermissionRequest (ShellCompositionTests: prompt.txt not found), theWakeOnRunMailAfterThePromptIsInTheTraceOfThePrompt (PromptFollowUpTests: the run settled before the condition), theBoundedRowsKeepEachWrittenByte (ExecuteProgressRowsTests: tokens.count == 1), aCommandAfterAModelSlotSwitchRecordsTheACPSessionID (ShellSessionOwnerTests), theRequestsOfASessionGoToItsOwnerAndOnlyAUserDeviceTakesIt (SessionOwnerTests: the run settled before the condition), aRestoreWithAnUndeliveredBackgroundRunKeepsItsRunEventsAtTheEnd (RestoreChatTemplateTests: time limit of 60 s).

Run 2 (221 s): theMCPServersOfASessionGetItsPresenceAlsoAfterResume (UserPresenceTests: presences.recorded == [recordedPresence]), thePauseReachesTheClientBeforeTheIdleAndStaysInTheHistory (MailDeliveryPauseTests: no reader opened the named pipe in 120 s).

Two of them end with "the run settled before the condition came". The settle period of a call is real time (6 s), so a slow machine can change the order.

## Change
- [ ] Find the timing cause of each failure and correct it.
- [ ] Two full `swift test` runs under load are green.
---
assignees:
- claude-code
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
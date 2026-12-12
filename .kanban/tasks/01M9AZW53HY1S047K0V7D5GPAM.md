---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9b4pevf9fqf16t1m41yc62x
  text: 'Lane H finding (2026-12-08): a schedule firing in the real agent cannot start its session today. `ScheduleSessionStarter.start` calls `RouterSessionDirectory.start(_:)`, which calls `AgentSessionLauncher.launchRootSession(for:)`, and that throws `SessionDirectoryError.noLauncher` ("Not available before ACPA-9 Step 7"). So each firing ends with the record `lastResult` "The session of firing N did not start: ...". ProcessSchedulesTests did not see it: they use an InMemorySessionDirectory. The new ScheduledAgentEndToEndTests (lane H) checks only that the schedule fires at the clock time through the real agent; the test of the answer of the firing waits for this card: implement the root launch (or `ScheduleSessionHost.openRootSession(for:)`) and add that test.'
  timestamp: 2026-12-08T15:35:00.719192+00:00
- actor: claude-code
  id: 01m9bjcsh0d7wsgn58hs2j9kzc
  text: 'Done in lane L commit d19cd1ae (with ^mjb8t4v): `ProcessSchedules` gives `ScheduleSessionStarter(registry:host:)` of Agents to the runner over `DirectoryScheduleSessionHost`; our copy and its tests are deleted; the folder tests moved to the host (`.folder` / `.newFolder` -> `<local>/schedules/folders/<schedule id>/`). The result is `RouterSessionDirectory.lastReply(of:)` (Router pin 1f1ad117).'
  timestamp: 2026-12-08T19:34:24.032093+00:00
- actor: claude-code
  id: 01m9fva2a54m671sr729hq8tq9
  text: 'TRIAGE 2026-12-10: DONE — on origin/main d19cd1ae (^mjb8t4v, ^7d5gpam): ProcessSchedules.swift:121-128 gives Agents'' `ScheduleSessionStarter(registry:host:)` over `DirectoryScheduleSessionHost` (Schedules/DirectoryScheduleSessionHost.swift + its tests); our own Schedules/ScheduleSessionStarter.swift is gone.'
  timestamp: 2026-12-10T11:27:09.637827+00:00
position_column: done
position_ordinal: ffffffffbb80
title: Use the shared ScheduleSessionStarter of Agents in place of our copy
---
Found in lane H (2026-12-08) at the Agents pin move to c8c9877: FoundationModelsAgents now has `public struct ScheduleSessionStarter: ScheduleFiringStarter` with the host seam `ScheduleSessionHost` (`openRootSession(for:)`, `mail(_:toOpenSession:)`). It reads the agent from the catalog, applies the folder rule (`ScheduleDefinition.firingFolder`) and sends the `notify` mail. Our `Schedules/ScheduleSessionStarter.swift` is a copy of the shared steps with the same name (the tests now name it `FoundationModelsACPAgent.ScheduleSessionStarter` because the name is ambiguous). Work: implement `ScheduleSessionHost` over the session directory (new root session, the result at the end of the first turn, the Trash reason), give `ScheduleSessionStarter(registry:host:)` to `ScheduleRunner` in `ProcessSchedules.make`, delete our copy, move its tests. Check the folder rule against our `workingFolder(of:)` (empty folders root) first.
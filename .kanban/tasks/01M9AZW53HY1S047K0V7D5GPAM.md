---
assignees:
- claude-code
position_column: todo
position_ordinal: da80
title: Use the shared ScheduleSessionStarter of Agents in place of our copy
---
Found in lane H (2026-12-08) at the Agents pin move to c8c9877: FoundationModelsAgents now has `public struct ScheduleSessionStarter: ScheduleFiringStarter` with the host seam `ScheduleSessionHost` (`openRootSession(for:)`, `mail(_:toOpenSession:)`). It reads the agent from the catalog, applies the folder rule (`ScheduleDefinition.firingFolder`) and sends the `notify` mail. Our `Schedules/ScheduleSessionStarter.swift` is a copy of the shared steps with the same name (the tests now name it `FoundationModelsACPAgent.ScheduleSessionStarter` because the name is ambiguous). Work: implement `ScheduleSessionHost` over the session directory (new root session, the result at the end of the first turn, the Trash reason), give `ScheduleSessionStarter(registry:host:)` to `ScheduleRunner` in `ProcessSchedules.make`, delete our copy, move its tests. Check the folder rule against our `workingFolder(of:)` (empty folders root) first.
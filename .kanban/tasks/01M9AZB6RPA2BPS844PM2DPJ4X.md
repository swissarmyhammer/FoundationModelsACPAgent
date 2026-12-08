---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9b10ds56r72jp05qk78v60j
  text: 'PRIORITY: testudoapp-a4 is blocked (its branch wip/package-move-step3 resolves Extras main b7e21769 and Agents main a2d5e9b3; ACPAgent 7f9fff13 fails with 180 errors). It needs lane H AND this card on our main, building on Extras main and Agents main. Do this lane right after lane H, then send testudoapp-a4 the ONE main id.'
  timestamp: 2026-12-08T14:30:32.997087+00:00
position_column: done
position_ordinal: ffffffff8980
title: 'Agents S7: move off the old per-session scheduler (pin Agents de5c352+)'
---
Agents main de5c352 (pushed 2026-12-08): the old per-session scheduler is GONE, no deprecated forms. At our Agents pin move (after lane H; lane H stays on Agents c8c9877):
- Move `ScheduledAgentEndToEndTests` and each `AgentRunner.schedule*` call to the schedules tool/endpoint (`SchedulesTool.make`, `SchedulesGraph`, `ScheduleRunner`).
- REMOVED: AgentScheduler, AgentScheduledTask, AgentScheduleRequest, AgentScheduleStore, AgentScheduleWorkSite, AgentScheduleFiring, AgentFiringStart, AgentRunnerReference, AgentScheduleReader, AgentScheduleNormalization, AgentScheduleNormalizing, ModelScheduleNormalizer; AgentRunner.schedule, .scheduledTask, .scheduledTasks, .cancelSchedule, .pauseSchedule, .resumeSchedule, .useScheduleStore, .restoreSchedules, .scheduler, .startFiring.
- The agents tool has NO schedule operations (a call gets a corrective naming the schedules tool); the agents endpoint has no schedule fields. Check our instruction texts, tool-list goldens and tests that name them.
- RENAMED: AgentScheduleDirectory → AgentRunnerDirectory; AgentRegistry.schedules → AgentRegistry.runners. AgentRunner.stop() takes the runner out of the directory itself.
- KEPT: AgentScheduleClock, SystemScheduleClock, ULID(writtenAs:).
- emptyTrash on the agents and schedules endpoints takes a REQUIRED input (`input: {}` empties the whole Trash).
- Next (not in this push): ScheduleRunner `machineName` (card ^pqkrxrw).
Old test debt: card ^6vsef6f (`theScheduledAgentFiresAtItsTime` waits in real time; give it the clock that the test moves). #agents #step-3-followup
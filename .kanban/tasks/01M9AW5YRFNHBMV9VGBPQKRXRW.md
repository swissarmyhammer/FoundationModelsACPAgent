---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9aw76h134vtpx5z2gpd5hta
  text: 'Agents (2026-12-08, not built yet; it sends the commit id): `ScheduleRunner(registry:machine:machineName:store:starter:clock:)` gets `machineName: String`, the display name that the user gave this Mac. Pass the same name that we give `SchedulesTool.make` and `SchedulesGraph` today. `start()` writes this Mac''s own file `<user layer root>/machines/<hashed id>.json` (atomic write). No other host call. The S7 push (old scheduler removal, with its id and the list of removed names) comes first: move `ScheduledAgentEndToEndTests` and the `AgentRunner.schedule*` calls in the same lane as that pin move.'
  timestamp: 2026-12-08T13:06:52.065872+00:00
position_column: todo
position_ordinal: d580
title: 'Schedules move between Macs: write this Mac into the machines file at host start'
---
User decision (2026-12-08, via the coordinator): a schedule can move between Macs, with a list of all Macs. Agents builds it and tells us what the host must call at its start: each Mac writes its id (our `MachineID`, Schedules/) and its display name into ONE machines file in the synced user layer. Our part: call that API at the start of the agent (with `ProcessSchedules` / `ScheduleSeams`, so a test gives a fixed id and name), and handle the case of no machine id (no write, a doctor line). Waits for the Agents API and its main id. Related: card ^mjb8t4v (the launcher). #step-3-followup #agents
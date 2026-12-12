---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9aw76h134vtpx5z2gpd5hta
  text: 'Agents (2026-12-08, not built yet; it sends the commit id): `ScheduleRunner(registry:machine:machineName:store:starter:clock:)` gets `machineName: String`, the display name that the user gave this Mac. Pass the same name that we give `SchedulesTool.make` and `SchedulesGraph` today. `start()` writes this Mac''s own file `<user layer root>/machines/<hashed id>.json` (atomic write). No other host call. The S7 push (old scheduler removal, with its id and the list of removed names) comes first: move `ScheduledAgentEndToEndTests` and the `AgentRunner.schedule*` calls in the same lane as that pin move.'
  timestamp: 2026-12-08T13:06:52.065872+00:00
- actor: claude-code
  id: 01m9czghy4nz3npm683mtmph3w
  text: 'Agents main cea2e1e (BREAK): `ScheduleRunner(registry:machine:machineName:store:starter:clock:)`: the new `machineName: String` is the display name the user gave this Mac (the same name we give `SchedulesTool.make` and `SchedulesGraph`). `start()` writes this Mac''s file `<user layer root>/machines/<id>.json` (atomic; a failed write is logged, the runner still starts). New in the schedules endpoint: `query machines { id name isThisMac lastSeen }`, `Schedule.onMachine`, `updateSchedule(input: { id, machine })` with "this" or an id from `machines`; each write of machine also writes `machineName`. AT the next Agents pin: pass the same machine name to the runner (one source of the name), and tests: the machines list holds this Mac with its name; a schedule moved to another machine does not fire here.'
  timestamp: 2026-12-09T08:42:53.252104+00:00
- actor: claude-code
  id: 01m9fv9ys9mxrckjy67qg626kq
  text: 'TRIAGE 2026-12-10: READY — the main part is on origin/main (ProcessSchedules.swift:120-122 passes `machineName: computerName()` to `ScheduleRunner`, d19cd1ae era; aScheduleOfAnotherMacDoesNotFireHere and aMacWithNoHardwareIDHasNoScheduler exist). Left: the test that the `machines` query holds this Mac with its name (no test names `machines {`/`isThisMac`), and the doctor line for a Mac with no machine id (no Doctor source names MachineID/schedules; today only an error log).'
  timestamp: 2026-12-10T11:27:06.025249+00:00
- actor: claude-code
  id: 01m9fwwmy36tknc5arnc849g22
  text: 'Picked up (lane M). Research: at Agents pin a1b38b6 the runner writes `<user layer root>/_machines/<id>.json` at `start()`, and `machines { lastSeen }` of this Mac is the modification time of that file (ScheduleMachineList), so a query of `lastSeen` proves the write through the public endpoint. The name came from `ProcessSchedules.computerName()` with no seam: this lane adds `machineName` to `ScheduleSeams` (the `live` seams read the computer name at each access, no stored copy), so a test gives a fixed name. Doctor row: `MachineIDDoctor` (category `schedules`) reads `MachineID.read(from:)` over the same seams: ok with name and id, or a warning with `MachineID.unavailableReason`.'
  timestamp: 2026-12-10T11:54:47.107172+00:00
- actor: claude-code
  id: 01m9fxpnnfas2p48bbra3yanx7
  text: |-
    ### implement — changed
    - evidence: commit 15ca625a on lane/doctor-rows (pushed): ScheduleSeams gets `machineName` (live seams read the computer name at each access); ProcessSchedules.make uses it; new Sources/FoundationModelsACPAgent/Doctor/MachineIDDoctor.swift (category schedules) registered last in DoctorCommand; tests: ProcessSchedulesTests.theMachinesListHoldsThisMacFromItsMachinesFile (machines query: this Mac, the fixed name, lastSeen set = the machines file was written), MachineIDDoctorTests (4), DoctorRegistryTests (12 components, fixed seams).
    - NOT YET BUILT OR RUN (runs held by the lead).
    - next: `/tmp/sah-build-remote swift test --filter 'Doctor|ProcessSchedulesTests|ScheduledAgentEndToEndTests'`.
  timestamp: 2026-12-10T12:08:59.823394+00:00
- actor: claude-code
  id: 01m9g1f7ffbwnxg008gy6p5see
  text: |-
    ### test — red (not from this lane's code)
    - evidence: same run as ^wa32pg8: "Test run with 129 tests in 24 suites failed after 1.565 seconds with 4 issues." theMachinesListHoldsThisMacFromItsMachinesFile, MachineIDDoctorTests (4), DoctorRegistryTests and ProcessSchedulesTests passed. Failures: ClusterAddressLockoutTests.theDoctorShowsTheChangedCluster and two ScheduledAgentEndToEndTests, each with "The test left 1 folders watched" (HarnessCleanup); see ^y022hpv. This lane's only change in ScheduledAgentEndToEndTests is the new `machineName:` argument; the runner wrote its machines file before this lane too (Agents a1b38b6).
    - next: the lead decides; no retry.
  timestamp: 2026-12-10T13:14:50.223584+00:00
- actor: wballard
  id: 01m9n30e5414qwgye67mvx8ssx
  text: 'Landed on main df7afc50 (240ab0df doctor row KanbanPurgedFilesDoctor; 2ad46658 machine seam + MachineIDDoctor; df7afc50 README). Filtered run green: 130 tests in 25 suites (MachineIDDoctorTests, KanbanPurgedFilesDoctorTests, DoctorRegistryTests, ProcessSchedulesTests, ScheduledAgentEndToEndTests, Doctor*).'
  timestamp: 2026-12-12T12:17:54.852443+00:00
position_column: done
position_ordinal: ffffffffff8580
title: 'Schedules move between Macs: write this Mac into the machines file at host start'
---
User decision (2026-12-08, via the coordinator): a schedule can move between Macs, with a list of all Macs. Agents builds it and tells us what the host must call at its start: each Mac writes its id (our `MachineID`, Schedules/) and its display name into ONE machines file in the synced user layer. Our part: call that API at the start of the agent (with `ProcessSchedules` / `ScheduleSeams`, so a test gives a fixed id and name), and handle the case of no machine id (no write, a doctor line). Waits for the Agents API and its main id. Related: card ^mjb8t4v (the launcher). #step-3-followup #agents
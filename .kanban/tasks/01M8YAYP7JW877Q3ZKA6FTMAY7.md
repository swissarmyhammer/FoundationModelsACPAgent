---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8ymfmhrgxvkv557pmk98m1z
  text: |-
    ### implement — changed (diagnostics only)
    - Not reproduced: 48 runs of PromptFollowUpTests in 4 parallel loops, 0 failures (Router e233cb20, ACPAgent a140727e). The one failure was on Router cc83c752.
    - Ruled out: `session/new` sends no `idle` state update, so a late first idle cannot end the wait.
    - Possible cause, not proved: a short `idle` from the state ledger while the call goes to the background.
    - Change: `waitForUpdatesBeforeSettle` now throws `WaitEndedOnFailure` with a trace of each state update and tool call update. A next failure shows which idle ended the wait. Then make a new card with that trace.
    - The full `swift test` passed: 3097 tests, 1 expected known issue.
  timestamp: 2026-12-03T19:00:46.776636+00:00
position_column: done
position_ordinal: ffffffd880
title: 'Timing flake: PromptFollowUpTests.aPromptEndsAtTheAnswerOfItsOwnMailWhileItsRunWaits'
---
## Observation
On 2026-12-03, one full `swift test` run failed at PromptFollowUpTests.swift:119 with this message: "the wait for the runCode call that returned its pending answer ended at the run settled before the condition came". The next full run passed. There was no source change between the two runs.

## Task
- [ ] Find the race. The wait looks for the pending answer of the call. Under load, the run can settle before the wait starts.
- [ ] Make the test wait for an event that does not race with the end of the run.
- [ ] Run the suite 20 times under load with no failure.
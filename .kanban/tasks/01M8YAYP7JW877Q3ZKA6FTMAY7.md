---
assignees:
- claude-code
position_column: todo
position_ordinal: '8180'
title: 'Timing flake: PromptFollowUpTests.aPromptEndsAtTheAnswerOfItsOwnMailWhileItsRunWaits'
---
## Observation
On 2026-12-03, one full `swift test` run failed at PromptFollowUpTests.swift:119 with this message: "the wait for the runCode call that returned its pending answer ended at the run settled before the condition came". The next full run passed. There was no source change between the two runs.

## Task
- [ ] Find the race. The wait looks for the pending answer of the call. Under load, the run can settle before the wait starts.
- [ ] Make the test wait for an event that does not race with the end of the run.
- [ ] Run the suite 20 times under load with no failure.
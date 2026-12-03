---
assignees:
- claude-code
position_column: todo
position_ordinal: '8280'
title: 'Timing flake: OrderlyShutdownTests.aShutdownEndsThePromptOfTheRootAsInterrupted'
---
## Observation
On 2026-12-03, one full `swift test` run on Router e233cb20 failed at OrderlyShutdownTests.swift:188: `stopReasons == [.unknown(PromptExecution.interruptedStopReasonValue)]` was false. The suite passed 3 times when it ran alone, and the next full run passed. There was no source change between the runs.

## Task
- [ ] Find the race. Under load, the shutdown can come before the prompt of the root is running, or the prompt can end with a different stop reason.
- [ ] Make the test wait until the prompt is running before the shutdown, and record the stop reason that it got.
- [ ] Run the suite 20 times under load with no failure.
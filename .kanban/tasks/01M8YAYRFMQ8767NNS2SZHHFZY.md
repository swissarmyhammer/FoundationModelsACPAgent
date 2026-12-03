---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8ykhcsaed3rfkm751wd7vad
  text: |-
    ### implement — changed
    - Cause 1 (test): the wait ended at any state update of the root. A `running` update came before the shutdown, so the wait could end before the `idle`, and the list of stop reasons was empty. Now the wait ends at an `idle` of the root.
    - Cause 2 (product): the teardown of the root notes the interrupt (`interruptOpenWork`), then `stopAgentRuns` ends the wait of the open `agents` call. Under load, the root model then ended its pass as `completed` before `session.close()` cancelled it, and the client got `end_turn` (seen: `stopReasons → [endTurn]`). `SessionProjector.endPrompt` now maps `completed` to `interrupted` too, when the shutdown noted the interrupt.
    - Evidence: before the fix, 1 failure in 45 runs (3 parallel loops). After it, 0 failures in 105 runs (3 and 4 parallel loops). The full `swift test` passed: 3097 tests, 1 expected known issue.
  timestamp: 2026-12-03T18:44:15.786093+00:00
position_column: done
position_ordinal: ffffffd780
title: 'Timing flake: OrderlyShutdownTests.aShutdownEndsThePromptOfTheRootAsInterrupted'
---
## Observation
On 2026-12-03, one full `swift test` run on Router e233cb20 failed at OrderlyShutdownTests.swift:188: `stopReasons == [.unknown(PromptExecution.interruptedStopReasonValue)]` was false. The suite passed 3 times when it ran alone, and the next full run passed. There was no source change between the runs.

## Task
- [ ] Find the race. Under load, the shutdown can come before the prompt of the root is running, or the prompt can end with a different stop reason.
- [ ] Make the test wait until the prompt is running before the shutdown, and record the stop reason that it got.
- [ ] Run the suite 20 times under load with no failure.
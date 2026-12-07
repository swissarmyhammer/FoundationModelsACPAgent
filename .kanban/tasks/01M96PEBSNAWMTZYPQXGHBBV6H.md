---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m988bkwv0jh22m4zck6gbx1g
  text: |-
    ### implement — changed
    - evidence: commit 1933c5ba on the branch `close-compaction` (on 515492be, on c8ec3a05). File: Tests/FoundationModelsACPAgentTests/ResumeNestedSessionsTests.swift (the fixture `recordChain` gives the first agent `ManualRunClock()`).
    - green: related suites (Resume, Restore, Redrive and others) 973 tests pass. Full `swift test`: 3366 tests in 361 suites pass, with the 2 expected known issues of the test support.
    - not proven: the failure is rare, so no red run of the original test exists with the old fixture. The cause comes from probe A and probe B (see the description).
    - next: review.
  timestamp: 2026-12-07T12:41:16.443691+00:00
- actor: claude-code
  id: 01m98epe4qmy8rc4ankdz82h8a
  text: |-
    ### Stopped for the pause (2026-12-07 08:32)
    - The commit is now 73f82711, on 68582cb2 with its pins. It is not pushed.
    - The full `swift test` with hang-watch.sh is green: 3387 tests in 365 suites, with the 2 expected known issues. Log: /private/tmp/claude-501/s/005059072056/scratchpad/cc-full13.log.
    - next: the push (by the coordinator), then review.
  timestamp: 2026-12-07T14:32:02.455395+00:00
- actor: claude-code
  id: 01m98n83gby187mjecn6fsbg1n
  text: |-
    ### Review (2026-12-07, second Mac)
    `review sha 73f82711~1..73f82711`: 0 findings (7 checks). The commit is on `main`. Done.
  timestamp: 2026-12-07T16:26:32.843550+00:00
position_column: done
position_ordinal: fffffffd80
title: '`theRootSaysIdleWithNoWorkWhenTheRedrivenRunsEnd(after: .kill)` can fail at a high load'
---
## What
Found during ^wywc9qn (2026-12-06). `RestoredRunStateTests.theRootSaysIdleWithNoWorkWhenTheRedrivenRunsEnd(after: .kill)` failed one time in two runs of 7d5ea39b, with no change of ^wywc9qn.
- Place: `Tests/FoundationModelsACPAgentTests/RestoredRunStateTests.swift:221`
- Message: `Expectation failed: last.saysNoWork && last.backgroundList.isEmpty`
- Load averages: 62.94 57.09 43.39

## The cause
The fixture, not the agent. `ResumeNestedSessionsTests.recordInterruptedChain()` "kills" the first agent: it suspends the sessions and never closes the agent, so the agent stays alive in the test process with the real run clock. After the inline wait (6 s), the `agents` calls of that agent go to the background, the model of its child goes on, and the child saves its old `index.md` over the end mark that the second agent wrote. A run whose end mark is gone or failed posts no result (`AgentRun.conclude`), so the claim of the root is never completed, and the root stays `running`. A killed process writes nothing, so this is not a real state.

Proof with two probes (removed after the run):
- Probe A, with a manual clock in the first agent: the end mark of the child was in its `index.md`. After an advance of the clock past the inline wait, the file changed back to the old record with no `endedAt`.
- Probe B: the end mark of the child throws. The root stayed `running`, and the trace had the same 28 event types in the same order as the failed run.

Not proven: that in the failed run the old save came exactly between the end mark and its read. That is a conclusion from the two probes.

## Work
- [x] Find the cause: does the agent send the states in a wrong sequence, or does the test look too early? Use a gate to show it, not a time. (Neither: the first agent of the fixture writes after the "kill".)
- [x] Check if ^wywc9qn already corrects it (a run settles after the runs that it started). (No: the cause is the fixture.)
- [x] Correct the cause. Do not make a time limit longer, and do not repeat the test until it passes. (The first agent gets a run clock that stands still.)
- [x] The full `swift test` is green.

A failed end mark in the product is card ^qdjsh5 (a fault of FoundationModelsAgents). #bug
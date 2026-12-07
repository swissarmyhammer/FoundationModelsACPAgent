---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m988b5awmrpfcvhtqj78wdmd
  text: |-
    ### implement — changed
    - evidence: commit 515492be on the branch `close-compaction` (on c8ec3a05). Files: Sources/FoundationModelsACPAgent/Agent/SessionLifecycle.swift, Tests/FoundationModelsACPAgentTests/SubagentCompactingParentTests.swift, ARCHITECTURE.md.
    - red: `aCloseCancelsTheOpenPromptDuringTheCompaction` did not end without the correction. The run was stopped 60 s after its start.
    - green: SubagentCompactingParentTests 8 tests (with 9 argument cases) pass. Related suites: 973 tests in 169 suites pass. Full `swift test` of the head with both commits: 3366 tests in 361 suites pass, with the 2 expected known issues of the test support.
    - not proven: the `.answerRuns` case of the cancel test passes only because the test releases the answer. See the need for Router.
    - next: review.
  timestamp: 2026-12-07T12:41:01.532867+00:00
- actor: claude-code
  id: 01m98epce8jnyvjwc24vbzbbxz
  text: |-
    ### Stopped for the pause (2026-12-07 08:32)
    - The commit is now 3ada4662, on 68582cb2 with its pins. It is not pushed.
    - The full `swift test` with hang-watch.sh is green: 3387 tests in 365 suites, with the 2 expected known issues. Log: /private/tmp/claude-501/s/005059072056/scratchpad/cc-full13.log.
    - next: the push (by the coordinator), then review.
  timestamp: 2026-12-07T14:32:00.712292+00:00
- actor: claude-code
  id: 01m98n82h4cv4m5x5w7mc10g2f
  text: |-
    ### Review (2026-12-07, second Mac)
    `review sha 3ada4662~1..3ada4662`: 0 findings (7 checks, 1 candidate refuted). ARCHITECTURE.md has no validator. The commit is on `main`. Done.
  timestamp: 2026-12-07T16:26:31.844326+00:00
position_column: done
position_ordinal: fffffffc80
title: A close with an open prompt can wait for a compaction of the session
---
## Why
Found in the second review of ^wywc9qn (2026-12-06), from reading the code only. The code is older than that card.

`cancelOpenPrompts` in `Sources/FoundationModelsACPAgent/Agent/SessionLifecycle.swift` sent `cancelAll()` and waited for the end of each open prompt before `close()`. Router runs the signals of a session one at a time, and a compaction is a signal too. So `cancelAll()` waits behind a compaction that runs, and only `close()` cancels a compaction. A close by the user with an open prompt could thus wait for the full compaction.

## What each request does while the root session compacts
The tests are in `SubagentCompactingParentTests`. Each one has three cases: an answer runs and the client asks for the compaction, a mail waits in the paused queue, and the answer itself started the compaction.
- `session/close`: before the correction, the close did not end. Now it cancels the compaction, and each prompt ends as cancelled before the response.
- The shutdown: it did not have the fault. It cancels the compaction, and the prompt ends as interrupted.
- `session/cancel`: the compaction completes, and then the prompt ends as cancelled. With a running answer and a requested compaction, the answer must also end by itself first. See the need for Router.

## The need for Router (read at 7d6f637a)
What the client does: an answer of a session runs, and its submission is open. The client asks for a compaction (`compact()`). Then the client cancels the work (`session/cancel`, which calls `cancelAll()`).

What happens now: `compactTranscript` gets its summary and then waits in `awaitNoOpenSubmission()` until the open submission ends. `cancelAll()` is a signal, so it waits behind the compaction. The submission that the compaction waits for is the one that the cancel must stop. So the cancel has no effect until the answer ends by itself. If the model or an inline tool call does not end, the cancel never has an effect. Only `close()` ends this state.

What must happen: `cancelAll()` and `cancelForeground()` stop the running answer also while a compaction runs or waits. The compaction can then apply its summary, because no submission is open. The mail that waits in the queue still gets its `cancelled`, and no mail overtakes the cancel. The agent has no other call for this.

The test: `SubagentCompactingParentTests.aCancelEndsTheOpenPromptAfterTheCompaction(openPrompt:)`, case `.answerRuns`. It releases `answerHold` so that the answer ends by itself. Without that release, the prompt stays open after the summary is complete, and the test does not end. When Router corrects this, remove the release, and the test must pass.

## Work
- [x] Write a test with a gate in the summarizer, not a time: close a session with an open prompt while it compacts. Use the harness of `SubagentCompactingParentTests`.
- [x] Test `session/cancel` and the shutdown in the same state, and write on this card what each one does.
- [x] If the test shows the fault, correct it with no time limit. Each open prompt still gets its answer with the stop reason cancelled.
- [x] If the fault is not possible, write the reason here and keep the test. (Not applicable: the fault was real.)
- [x] If only Router can correct it, write the exact need, and the coordinator asks Router.
- [x] The full `swift test` is green. #bug
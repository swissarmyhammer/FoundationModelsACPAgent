---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m98dhtv4vfs9b83b378jbmtm
  text: |-
    ### implement — changed
    - evidence: commit 6cadde67 on the branch `close-compaction` (on a2e1fb19, 828421ff, 1310adb9; pins of 1310adb9). Files: Sources/FoundationModelsACPAgent/Agent/SessionNameAnnouncement.swift (new), Sources/FoundationModelsACPAgent/Agent/SessionSetup.swift, Tests/FoundationModelsACPAgentTests/SessionNameOrderTests.swift (new), ARCHITECTURE.md.
    - red: `SessionNameOrderTests` without the correction: `name < echo` failed, name at 2, echo at 0.
    - green: `SessionNameOrderTests` passes. Related suites: 564 tests in 49 suites pass. One full `swift test` with hang-watch.sh: 3379 tests in 364 suites pass, with the 2 expected known issues. Log: /private/tmp/claude-501/s/005059072056/scratchpad/cc-full12.log.
    - not proven: the run is on 1310adb9 with its pins, not on 68582cb2.
    - next: review.
  timestamp: 2026-12-07T14:12:03.044422+00:00
- actor: claude-code
  id: 01m98epfyg11n3ahkzjqkrx47v
  text: |-
    ### Stopped for the pause (2026-12-07 08:32)
    - The commit is now f902f49c, on 68582cb2 with its pins. It is not pushed.
    - The full `swift test` with hang-watch.sh is green: 3387 tests in 365 suites, with the 2 expected known issues. Log: /private/tmp/claude-501/s/005059072056/scratchpad/cc-full13.log. This closes the note "not yet on 68582cb2" of the last item.
    - next: the push (by the coordinator), then review.
  timestamp: 2026-12-07T14:32:04.304959+00:00
- actor: claude-code
  id: 01m98na0bfdx21bsf73jjsjcrp
  text: |-
    ### Review (2026-12-07, second Mac)
    `review sha f902f49c~1..f902f49c`: 0 findings (7 checks). ARCHITECTURE.md has no validator. The commit is on `main`. Done.
  timestamp: 2026-12-07T16:27:35.151119+00:00
position_column: done
position_ordinal: fffffffe80
title: '`theFirstPromptSendsNoSessionInfoUpdate` failed one time at a high load'
---
## What
Found in the full test of the branch `close-compaction` (on 1310adb9, with the pins of the common move), 2026-12-07. Log: `/private/tmp/claude-501/s/005059072056/scratchpad/cc-full9.log`.
- Place: `Tests/FoundationModelsACPAgentTests/PromptExecutionTests.swift`, `theFirstPromptSendsNoSessionInfoUpdate()`
- Message: `Expectation failed: Self.sessionInfoTitles(in: Self.updatesOfFirstPrompt(in: updates)).isEmpty`. The titles were `[.value("PromptExecutionTests-repo-89FBAA4F-…")]`: the default name of the session, not a title from the prompt text.
- Load averages: 73.64 at the start of the run, 186.24 at its end. The test took 176 s.

## The cause
A fault of the product, not only of the test. `RoutedACPAgent.announceName(of:sessionId:)` sends the `session_info_update` with the name in the deferred work of `session/new` (and of `session/fork`). The connection of FoundationModelsACP runs the deferred work of each request in a task of its own, after its response. The echo of a prompt goes out in the deferred work of the `session/prompt` request. A client can send its first prompt as soon as it has the response of `session/new`, so nothing orders the two. A client could thus see the name after the echo of its first prompt. The product promises the other order: D199 (b), and the test `aNewSessionSendsItsDefaultNameBeforeTheFirstPrompt`.

The proof with a gate: `SessionNameOrderTests` keeps back the frame of the name on the wire (`FrameHoldingTransport`) and sends the first prompt. Without the correction, the echo went out while the wire kept the name: the echo at position 0 and the name at position 2 on the stream of the session.

Router e82be3df did not change this. It changes only how the directory reads the summary of a recorded session. A recorded root session with no title still reads all sessions for its default name, so the default title keeps its count. A new live session gets its name at the registration, before the `session/new` response, as before.

## The correction
Each `ActiveSession` has a `SessionNameAnnouncement`. `announceName` begins it before the response, and its deferred work marks it sent after the post, or when the work will never run. `ActiveSession.insertUserMessage` adds a deferred step before the echo that waits for it. The deferred steps of one request run in order, so the echo comes after the name, and the prompt response is not delayed. This covers a model prompt and a slash command, because both insert the user message through this method.

## Work
- [x] Find the cause with a gate, not a time: does the agent send the default name late, or does the test read a late update of `session/new` as an update of the prompt?
- [x] Correct the cause. Do not repeat the test until it passes.
- [x] The full `swift test` is green. (On 1310adb9 with its pins; not yet on 68582cb2.) #bug #test-failure
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m95m4vdbzywmz1cfkpk73ay7
  text: |-
    Root cause of the PromptFollowUpTests hang: Multitool cdebdcc9 ("background tools have no timeout unless the host sets one") removed the 120 s timeout window of a runCode call. That window was a sleeper on the run clock. askInTheBackground waits with `ManualRunClock.waitForSleepers(atLeast: 2)`, but now only 1 sleeper (the settle period) exists. A probe printed `sleepers=1`. The wait never ends, so anOpenQuestionReportsRequiresActionUntilItEnds and backgroundWorkWithNoPromptOpenGivesRunningThenIdle hang. The fix sets sleepersInTheSettlePeriod to 1. After the fix, PromptFollowUpTests: 12 tests pass in 6.8 s.

    Other discoveries:
    - Each of the other six suites passes alone (ExternalSessionIndexTests 4 s, ExternalSessionIndexScaleTests 17 s, SessionListTests 42 s). In a group run, a sample of ExternalSessionIndexScaleTests shows workers busy in FakeExternalSessionFileSystem reads (CPU work on 30,000 fake files), not a deadlock.
    - `swift test` output to a file is fully buffered, so a hung run shows no output. Run the swiftpm-testing-helper directly with `--event-stream-output-path` to see which tests are open.
    - `timeout N swift test` kills swift-test but leaves the swiftpm-testing-helper process alive. Kill it by hand.
    - Previous pins (from the reflog of .build/checkouts): Router 795284a, Extras a9b2008, Multitool 65732d3, Agents 1546825, ACP 0076902, ACPClient fed61b9, Cluster bbcfe41, Kanban c8e0ec4, CodeContext e4b4c3f.
  timestamp: 2026-12-06T12:09:34.379960+00:00
- actor: claude-code
  id: 01m95n5rj374wcvf0hre37xbdq
  text: |-
    ### implement — changed
    - evidence: 1 file — Tests/FoundationModelsACPAgentTests/PromptFollowUpTests.swift (sleepersInTheSettlePeriod 2 -> 1, and its doc comment). Cause: Multitool cdebdcc9 removed the default 120 s runCode timeout window, which was the second sleeper on the ManualRunClock. RED: PromptFollowUpTests hung (2 tests open forever; a probe showed sleepers=1). GREEN: PromptFollowUpTests 12/12 pass in 6.8 s. The full `swift test --skip-build` now ends: run 1 3146 tests in 330 s, run 2 3146 tests in 221 s. Each run had load-sensitive failures (6, then 2, a different set each time; load average 30 to 120 from other sessions). Each failing test passes alone. They are recorded on new card ^wt1ads5.
    - The other six suites of the card did not hang: they were open only because the run never ended. ExternalSessionIndexScaleTests is slow under load (17 s with a low load, 70 s at load 114), but a sample shows its workers busy, not deadlocked.
    - next: test step. The full run is not green yet because of the ^wt1ads5 failures under load.
  timestamp: 2026-12-06T12:27:32.803899+00:00
- actor: claude-code
  id: 01m95nrzgtw1hnb19gsk4tcb06
  text: |-
    ### review — clean
    - evidence: review sha b4432e11~1..b4432e11 — 0 findings (confirmed 0, refuted 0, attempted 7, failed 0). 1 file reviewed. 4 .kanban/ files are excluded by .reviewignore.
    - next: none. The task is in done.
  timestamp: 2026-12-06T12:38:02.522278+00:00
- actor: claude-code
  id: 01m95nse6fdw7kw5kgy0hgf5s6
  text: |-
    ### finish iteration 1 — clean
    - implement: changed — Tests/FoundationModelsACPAgentTests/PromptFollowUpTests.swift (cause: Multitool cdebdcc9)
    - test: green — swift test --skip-build, 3154 tests, 0 failed
    - commit: b4432e11
    - review: clean — 0 findings; task in done
  timestamp: 2026-12-06T12:38:17.551693+00:00
position_column: done
position_ordinal: ffffffdd80
title: Seven external session suites hang in swift test on main fbb4e37f
---
## Problem
On main fbb4e37f, with the family pins at their main heads (Router 7bc06f9, Extras 43c8e11, CodeContext a2e2ca6), `swift test --skip-build` stops after about 5 s and never ends. The same hang occurs with no local change (found during ^z2s3rc1).

The suites that do not end: ExternalSessionCountsTests, ExternalSessionFolderStateTests, ExternalSessionIndexScaleTests, ExternalSessionIndexTests, PromptFollowUpTests, SessionListTests, TranscriptSearchExternalTests.

Tests that start and do not end include "a full build reads each file of the store", "a build after a load of the index file reads no file", "an index file that the index cannot use causes a new build", threePageWalkSeesEverySessionOnceAcrossTwoProjects(), backgroundWorkWithNoPromptOpenGivesRunningThenIdle().

## Change
- [ ] Find the cause of the hang and correct it.
- [ ] The full `swift test` ends and is green.
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m975sas3752vdqt845vq6mbc
  text: |-
    ### implement — changed

    Commit fdcd449d. New reasons: `spawnFailed`, and `tooManyOpenFiles` for EBADF, EMFILE and ENFILE. The local pin of Multitool is 76c4ab64, which contains 00e94576.

    Why the code does not read `stdioError` from `MCPServerError`: since ac8139cf the agent calls `connect(via:)` with no policy, and Multitool then throws the `StdioServerProcessError` directly. The typed direct error is sufficient, so this card does not wait for `ConnectFailureReason` of Multitool (21adc4f9).

    RED: the new tests on the old mapping gave 10 issues, each with `connectFailed`. GREEN: 58 filtered tests in 5 suites passed. Full `swift test --skip-build` of 204d3b04: 3355 tests in 361 suites passed, 2 known issues of the harness, zero warnings in the build.
  timestamp: 2026-12-07T02:37:05.699152+00:00
- actor: claude-code
  id: 01m98ajptj2v3138f2mzn4r6dx
  text: |-
    ### review — clean
    - evidence: `review sha fdcd449d~1..fdcd449d`: attempted 7, failed 0, skipped 0, refuted 0, confirmed 0. 2 files reviewed, 0 not reviewed.
    - the card has no earlier findings, and each item of the work is checked.
    - next: none. The card goes to `done`.
  timestamp: 2026-12-07T13:20:05.972298+00:00
- actor: claude-code
  id: 01m98ajx5jsym12sq2x745qbww
  text: |-
    ### finish iteration 1 — clean
    - implement: changed — a failed spawn has the reason `spawnFailed`, and EBADF, EMFILE and ENFILE give `tooManyOpenFiles`.
    - test: green — full `swift test` at 3d4a4b8e: 3363 tests in 361 suites, 0 failures, 2 known issues on purpose.
    - commit: changed — fdcd449d on origin/main.
    - review: clean — 0 findings.
  timestamp: 2026-12-07T13:20:12.466460+00:00
position_column: done
position_ordinal: fffffff780
title: A failed spawn of a stdio MCP server has its own reason
---
## What
FoundationModelsMultitool 89d2ff1e (head 00e94576, its task ^2jfp1wk) checks each file action of a stdio spawn. A failure gives `StdioServerProcessError.spawnFailed(command:errno:)`. `MCPServerError.backoffExhausted` and `connectConfigurationFailed` carry it as the typed `stdioError`.

Today `FailureReason` in `Sources/FoundationModelsACPAgent/Tools/MCPComposition.swift:175` has no row for a failed spawn. It gives the general text "The connect to the server failed.". Its table also matches only a direct `StdioServerProcessError`, not one that an `MCPServerError` carries.

Do this after the first mount of the `marketplaces` tool is pushed. The local pin of Multitool is 109c6b2b.

## Work
- [x] Move the Multitool pin to 00e94576 or newer. The build has zero warnings from Sources/ and Tests/.
- [x] `commandNotAbsolute` and `notAvailable` still get their own reason. (Changed solution: since ac8139cf the agent calls `connect(via:)` with no policy. It throws the stdio error directly, so no `MCPServerError` carries it in our path, and the code does not read `stdioError`.)
- [x] A failed spawn has its own reason. With EBADF, EMFILE or ENFILE, the text tells of too many open files.
- [x] The text has no secret and no environment value.
- [x] Tests for each row, with the real error types.
- [x] The full `swift test` is green.
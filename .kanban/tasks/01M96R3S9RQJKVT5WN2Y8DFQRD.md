---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m975sfsgdbvqgnvaszx9ahb1
  text: |-
    ### implement — changed

    Commit 528d3df4. `acp-agent doctor` has one more row, "the shell logs": the number, the total size and the folder. The row always passes, because there is no source for a size that is too large. The code reads the size of each file only, and removes nothing. An absent folder gives 0 logs, and a folder that does not read is in the row by its path.

    RED: 4 tests of `HomeDoctorTests` failed before the change. GREEN: 76 doctor tests in 11 suites passed. Each test has a temporary home. Full `swift test --skip-build` of 204d3b04: 3355 tests in 361 suites passed, 2 known issues of the harness.
  timestamp: 2026-12-07T02:37:10.832190+00:00
- actor: claude-code
  id: 01m98b2x8stp93qnnwtka05g7v
  text: |-
    ### review — clean
    - evidence: `review sha 528d3df4~1..528d3df4`: attempted 7, failed 0, skipped 0, refuted 0, confirmed 0. 4 files reviewed, 1 not reviewed (README.md, no validator).
    - the card has no earlier findings, and each item of the work is checked.
    - next: none. The card goes to `done`.
  timestamp: 2026-12-07T13:28:56.857989+00:00
- actor: claude-code
  id: 01m98b31nzkbsg8rcnfwx3bbnm
  text: |-
    ### finish iteration 1 — clean
    - implement: changed — `acp-agent doctor` shows the number and the total size of the shell logs, and their folder.
    - test: green — full `swift test` at 3d4a4b8e: 3363 tests in 361 suites, 0 failures, 2 known issues on purpose.
    - commit: changed — 528d3df4 on origin/main.
    - review: clean — 0 findings.
  timestamp: 2026-12-07T13:29:01.375005+00:00
position_column: done
position_ordinal: fffffff880
title: The doctor shows the total size of the shell logs
---
## Why
Nothing removes the shell logs of the agent, and one file on this computer has 123 MB (2026-12-06). The user must see this. The coordinator accepted this part; the lifetime of a log is a separate card that waits for a decision of the user.

Do this after the card "Only the user can read the shell log and its folder".

## Work
- [x] The doctor shows the number and the total size of the shell logs in the local root of the agent, and the path of their folder.
- [x] It is information only. There is no threshold and no warning for a size, because there is no source for such a number.
- [x] The doctor reads only the size of the files, not their content, and it removes nothing.
- [x] A folder that is missing or not readable gives a clear line and no failure of the doctor.
- [x] Tests with a temporary home, and docs.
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
position_column: doing
position_ordinal: '8780'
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
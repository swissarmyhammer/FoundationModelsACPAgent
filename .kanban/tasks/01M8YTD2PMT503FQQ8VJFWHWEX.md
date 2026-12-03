---
assignees:
- claude-code
position_column: todo
position_ordinal: '80'
title: PromptFollowUpTests and CancellationTests leave `cat release.fifo` processes after the run
---
## Fault
After a full `swift test` (2026-12-03), 9 `cat release.fifo` shell processes stay alive. Their working folders are from these tests:
- PromptFollowUpTests-after-idle (x3)
- PromptFollowUpTests-own-mail (x3)
- PromptFollowUpTests-traced-wake (x2)
- CancellationTests-mail (x1)

Each process waits for a writer on a named pipe that the test made. They stay until a person ends them with `pkill`. Over many runs they accumulate.

## Task
- [ ] Find why the run of each test is not ended at the close of the harness (the run is not cancelled, or the cancel does not end the shell child).
- [ ] Fix it in the product if a closed agent leaves a shell child alive. Otherwise, the test writes to the pipe or ends the run before its end.
- [ ] Add a check: after these suites, no shell child with a working folder of the test stays alive.
- [ ] The full `swift test` passes, and `pgrep -f 'cat release.fifo'` finds nothing.
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m978n76e0ph1fh9nfbrzjf09
  text: |-
    Kanban `main` 508ac54 corrects its side (coordinator, 2026-12-06; 2050 tests there). It confirms the sequence of this card. `tasksRemoved` now also names a task that the reader never saw live. One limit stays: a tool made and removed the task file, and the batch names only the folder; nothing on the disk tells of that task.

    The pin can move only in step 3 (^zjbkcwk): between our pin 58b1a9c5 and 508ac54, Kanban uses the new registry (1809770).

    Two parts:
    - [ ] Now, with no pin: the test `theAdapterGivesTheTaskOfAWriteAndTheIdOfADelete` gets an end that is a fact (each event of the writes of the test itself is read), and not a time.
    - [ ] In step 3: our catalog ignores an id in `tasksRemoved` that it does not know, or that comes two times. Test both.
  timestamp: 2026-12-07T03:27:16.686776+00:00
position_column: todo
position_ordinal: a680
title: A board catalog reader gets the removal of a task that was made and deleted quickly
---
## Why
Found by reading during ^jwb3qxw (2026-12-06), not proven by a run. A task that is written and deleted in a short time can stay in a reader of the board catalog until the next stamp compare. `theAdapterGivesTheTaskOfAWriteAndTheIdOfADelete` (a40fd85b) then waits with no end. This can be the cause of one test run that stopped with no CPU use. That is also not proven.

## The sequence
1. `BoardContentCatalog.changes()` starts the watch in a task, and the test writes the task "lion" at the same time.
2. Kanban reads its first board before the write. Our catch-up in `follow` finds a new stamp and gives `changed(lion)`.
3. The test deletes "lion" before Kanban reads the FSEvents batch of the first write.
4. Kanban compares "no lion" with "deleted lion". `BoardFolderDiff.removedTaskID` needs a task that was live before, so it gives no `tasksRemoved`.

## Whose work
By reading, the correction belongs to FoundationModelsKanban (58b1a9c5): give `tasksRemoved` for each changed task that is not live after the change. The coordinator has the message.

## Work
- [ ] Prove the sequence with a gate in our catalog or in Kanban, and write the result here.
- [ ] When the Kanban id comes, move the pin. Or correct our catch-up, if the proof shows that the fault is ours.
- [ ] The test fixes the sequence with a gate, and does not wait with no end for an event that can be missing.
- [ ] The full `swift test` is green. #bug
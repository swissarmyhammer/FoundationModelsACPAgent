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
- actor: claude-code
  id: 01m9fvawrsasj4b10xf49x0486
  text: 'TRIAGE 2026-12-10: READY — the Kanban correction (508ac54) came with the step 3 pin move (Kanban now tracks its main, resolved 0e07acdd). Our part is not done: `theAdapterGivesTheTaskOfAWriteAndTheIdOfADelete` (`BoardContentCatalogTests.swift:178`) still waits through `firstChange` (`:98`) with no end, and there is no test that the catalog ignores an unknown or repeated id in `tasksRemoved`. Size: small.'
  timestamp: 2026-12-10T11:27:36.729992+00:00
- actor: claude-code
  id: 01m9fw6x6xerr14vtp1fyzkdbm
  text: |-
    Lane L picked up (worktree FoundationModelsACPAgent-laneL, branch lane/board-removal on origin/watcher/one 132d0e1a, Kanban 9847ed15). Research:
    - Kanban 9847ed15 `BoardFolderDiff.kinds` gives one batch in a fixed order: boardChanged, tasksChanged, tasksRemoved; all removed ids of a batch go in ONE tasksRemoved. `removedTaskID` no longer needs a task that was live before. So the fix of Kanban is in the pin; no Kanban change is needed.
    - End of the adapter test: after the lion, the test also trashes the zebra (live before the watch, known to Kanban and to the catalog), and reads until the removal of the zebra. The lion's removal comes in the same change or before it. A sentinel write in the same batch does NOT work: tasksChanged comes before tasksRemoved in a batch.
    - Meaning of "an id that the catalog does not know": the tasks live when the watch of the stream starts (a direct read of the source, which does NOT record the given stamp, so the catch-up of another stream is kept), plus each task id that a read of the agent gave (shared, beside the given stamps). The watch-start read is necessary: a host with a persistent index (Spotlight) can hold a task from an earlier process that no read of this process gave. A failed watch-start read means "cannot tell": every id then passes, so a removal is never lost. A repeat: each stream keeps the ids that it gave as removed; a later `changed` of the id clears it.
  timestamp: 2026-12-10T11:42:54.685506+00:00
- actor: claude-code
  id: 01m9fxfwfc62ym2v4gbzq035yx
  text: 'Design change by the lead (2026-12-10): a set that only grows is a fault in a long-lived process. The first design (one shared set of given ids for each folder, which only grew, and a `removed` set for each stream) is replaced. Now `BoardGivenReads` (was `BoardGivenStamps`) keeps the tasks of each OPEN watch (`BoardWatchTasks`: `known(Set)` or `unknown` when the start read failed). `follow` opens the watch before the start read and closes it in `defer`. A read adds its ids to each open watch of the folder. A delivered removal takes its ids away, so a repeat gives nothing. The last close of a folder removes the folder''s entry. New test `theTasksOfAWatchGoAwayWithTheirRemovalAndWithTheClose`: 3 tasks are made and removed, the set is `[.known([])]`, and after `finishEventStreams` and the end of the catalog stream, `watchTasks(of:)` is nil. RED of the first two tests was seen (both failed at their expectation, 0.046 s). The size test was written after the redesign code, because the lead''s message came after the GREEN code.'
  timestamp: 2026-12-10T12:05:17.420172+00:00
- actor: claude-code
  id: 01m9fxgez9q14s1xbmx5384rr1
  text: |-
    ### implement — stuck
    - evidence: code and 4 tests written in the lane L worktree (FoundationModelsACPAgent-laneL, branch lane/board-removal, NOT committed): Sources/FoundationModelsACPAgent/Catalog/BoardContentCatalog.swift, Tests/FoundationModelsACPAgentTests/BoardContentCatalogTests.swift. RED seen (2 tests failed at their expectation). The GREEN run `/tmp/sah-build-remote swift test --filter 'BoardContentCatalogTests|OneProcessHostTests'` did not run two times, exit 73: "no connection to runner@m3u1.local" / "m5u1.local is held by an EXCLUSIVE run" / "run this command here through /tmp/sah-build". The lane order forbids a local .build.
    - next: the lead allows a local run through /tmp/sah-build, or m3u1 comes back; then run the filtered run one time, commit, push lane/board-removal.
  timestamp: 2026-12-10T12:05:36.361058+00:00
- actor: claude-code
  id: 01m9fxhbvgftycvqq1h3ma8ktp
  text: 'The lead accepted: (1) a failed live read sends every removal, also a repeat (doc on `BoardWatchTasks.unknown`); (2) `watchTasks(of:)` stays internal, with a doc line that the size test reads it. No local build. Waiting for the lead''s message that a remote runner accepts again, then one green run remote, commit, push lane/board-removal.'
  timestamp: 2026-12-10T12:06:05.936263+00:00
- actor: wballard
  id: 01m9n3px1bdz5hb52ejeydwhr4
  text: 'Root cause was Kanban; fixed in FoundationModelsKanban 508ac548, already in the pin on main. WIP 304c8fb8 NOT landed: its removal filter would drop removals a reader needs and it weakened the adapter test. Landed instead 62b91569: gated test theRemovalOfATaskThatTheCatchUpGaveReachesTheReader. BoardContentCatalogTests 5 tests green incl. the real-Kanban adapter test.'
  timestamp: 2026-12-12T12:30:10.987752+00:00
position_column: done
position_ordinal: ffffffffff8780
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
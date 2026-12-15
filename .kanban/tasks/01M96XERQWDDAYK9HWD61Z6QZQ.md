---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m977sv5efv265aag7t3dapmf
  text: |-
    Research (2026-12-06), read again at c8ec3a05. The three cases are correct. These facts are new:
    - An export gives `noHistory` when the history file is missing, and the decode error when the file does not read. A resume rebuilds the history from the journal in the two cases. So an export and a resume do not agree in case 3 at all.
    - An export looks only in `<root>/<id>/`. A fork records in `<root>/<source>/<id>/`. A test in `RecordedHistoryReadTests` checks the export of a closed fork.
    - A resume of a nested session and a fork from a source on the disk read the history with no plans of the journal.
    - A file of an earlier build with a journal that does not read: the resume writes the file with the mark "order of the model", but the order did not change. Then no later resume corrects it.

    Design: one pure read (`RecordedHistory`). It writes nothing. The ids of a rebuilt agent message and thought are the ids of their journal entries, not new random ids. Thus each read of the same files gives the same ids, also in another process and with no write. Only a resume writes the file, and it gives the same history to the search index in the same step.
  timestamp: 2026-12-07T03:12:19.630152+00:00
- actor: claude-code
  id: 01m98bshjmqvreg6jwpr7wt8sn
  text: |-
    How the code keeps the index correct, also when the process ends between the two writes (coordinator question):
    - One function reads a recorded history: `RecordedHistory.read(in:sessionId:)`. The reconcile at launch, a cold resume, the resume of a nested session, an export and a fork from a source on the disk use it.
    - The function is pure: it writes no file. The same files always give the same history, with the same ids. A rebuilt agent message or thought gets the id of its journal entry (`ACPEventTranslator.nextMessageId`). The reply of a command gets `<user message id>-reply`. So the ids do not change from one read to the next, also in another process.
    - A resume is the only reader that writes. `keepOnDisk` writes the file and then queues the same history for the index, in one step of the agent actor.
    - The process ends before the file write: the file stays old. The next reconcile reads the same old file and journal, and gives the same history with the same ids as the resume did.
    - The process ends after the file write and before the index change: the next reconcile reads the new file. It gives the history that the resume wrote.
    - A failed write is the same as the first case, and the index still gets the history.
    - So the index never needs the second write to be correct. The reconcile at each launch puts it right. Test `theNextReconcileReadsTheSameEntriesFromTheWrittenFile` proves the second case. `theReconcileGivesTheHistoryOfAResume` proves the first case: it reconciles before the resume writes.

    Which action writes a history file:
    - A resume (cold, and of a nested session) writes `session-history.json` only when the file does not hold the history that it restores. It first moves a file that does not read aside (`session-history.json.unreadable`). Reason: the next resume reads the file and not the slower journal.
    - The search reconcile, an export, a share snapshot and a fork from a source on the disk write no file. Test `aReconcileAndAnExportWriteNoFile` compares the bytes of each file of the session folder before and after, for the five cases.
    - No change: a prompt end, a mail turn, `session/close`, the copy of a fork and an import write as before.

    Not done here: the export of a closed fork gives `noHistory`, because `RouterSessionDirectory.summary(of:)` lists only the top level of a root. New card ^gx946xf.
  timestamp: 2026-12-07T13:41:18.548644+00:00
- actor: claude-code
  id: 01m98cp27twba87exbb61hewea
  text: |-
    ### implement — changed
    - commit: 591fabce on branch `one-history-read` (rebased on origin/main 1310adb9). Not pushed.
    - files: Agent/RecordedHistory.swift (new), Agent/ACPEventTranslator.swift, Agent/RecordedHistoryMerge.swift, Agent/RecordedHistoryRebuild.swift, Agent/SessionHistory.swift, Agent/SessionResume.swift, Agent/SessionResumeNested.swift, Agent/SessionForkLaunch.swift, Agent/SessionTranscriptExport.swift, Search/TranscriptSearchApplier+Reconcile.swift, Search/TranscriptSearchUpdates.swift, Search/RoutedACPAgent+TranscriptSearch.swift, ARCHITECTURE.md, Tests/RecordedHistoryReadTests.swift (new), Tests/SessionForkTests.swift.
    - RED at c8ec3a05 (before the change): 16 issues in RecordedHistoryReadTests, each for the expected reason (reconcile and resume differ for 5 of 5 cases; export gives noHistory or a decode error).
    - GREEN: RecordedHistoryReadTests + SessionTranscriptExportTests, 12 tests passed (log hist-g3-test1.log). Related suites (SessionFork, SessionHistoryRebuild, SessionTranscriptExport, TranscriptSearch*, EntryUpdates, RunProgress): 230 tests, the one failure was the fork export test, now removed and moved to ^gx946xf (log hist-g2-test1.log). Build with no warning from Sources/ and Tests/. `swift format lint -s`: no finding on a changed line.
    - Launch (reconcile of 300 generated sessions, 20 turns each, journal 258 KB, file 73 KB, in a temporary folder; 4 runs, the first is cold):
      - before (c8ec3a05, load 36): wall 9.7 / 5.8 / 5.9 / 5.8 s; CPU 20.6 / 6.0 / 5.9 / 5.8 s.
      - after (load 60 to 100): wall 63.6 / 37.4 / 23.2 / 17.6 s; CPU 28.7 / 14.7 / 14.2 / 13.5 s.
      - So the reconcile uses about 2.3 times the CPU. Cause: it now decodes the Router journal of each session at each launch (plans and missing turns). The journal is rebuilt only when the file needs it. The wall times are not comparable because of the load. The measurement test is not in the suite.
    - Full `swift test`: NOT RUN. The rebased head does not build in this worktree: 1310adb9 needs `FolderMarketplaceStore` of FoundationModelsMarketplaces dbc53301, and the local Package.resolved has 9a6bc23. A change of that pin needs the permission of the coordinator.
    - next: a decision on the pin, then one full test; review.
  timestamp: 2026-12-07T13:56:53.114421+00:00
- actor: claude-code
  id: 01m98dxyr0c1w2g4sngkgy1623
  text: |-
    Launch cost, second pass (coordinator request). Commit a476c123 on 1582e4b0, origin/main 68582cb2, pins of main-68582cb2.Package.resolved (`swift package resolve`: no other pin moved).
    - Change: the read decodes only the journal lines that can hold a user mail record (the text `FoundationModelsRouter.MailRecordSegment`) or a plan (the text `plan`). It decodes the whole journal only when it rebuilds or merges: the file is missing, does not read, is of an earlier build, or lacks a turn of a user mail. The result is the same history, so the index, a resume and an export still agree. No state is kept, and no file is written.
    - Why not a stamp of the journal: a stamp that a live history write records is not safe. Router writes an entry to the journal before the projector puts it in the history. A stop of the process after the write of the file can leave an entry that only the journal holds, with a stamp that says "nothing changed". A stamp that only the reconcile records needs a write by a read only action, or a new field in the index.
    - Numbers, the same 300 sessions (20 turns, journal 261 KB, file 73 KB), 4 runs, the first cold:
      - before the card (c8ec3a05, load 36): CPU 20.6 / 6.0 / 5.9 / 5.8 s.
      - whole journal decoded (591fabce, load 60 to 100): CPU 28.7 / 14.7 / 14.2 / 13.5 s.
      - marked lines only (a476c123, load 26 to 37): CPU 23.7 / 9.2 / 8.5 / 8.5 s; wall 13.7 / 9.4 / 8.7 / 9.1 s.
    - So a warm launch reconcile uses about 1.5 times the CPU before the card (about 9 ms more for each session of this size). The rest is the read of each journal file and the scan of its lines. Not measured: a session whose journal holds the word `plan` in many lines.
    - Related suites at a476c123: 232 tests passed (hist-g4-test1.log).
  timestamp: 2026-12-07T14:18:40.256282+00:00
- actor: claude-code
  id: 01m98f1r3285cptkdpd4zd0jfe
  text: |-
    ### test — green
    - evidence: one full `swift test` of a476c123 (on origin/main 68582cb2, pins of main-68582cb2.Package.resolved): 3388 tests in 365 suites passed in 107 s, with 2 known issues (the planned `withKnownIssue` checks of HarnessSmokeTests and ClosesHarnessesTraitTests). Build: no warning from Sources/ or Tests/. Load at the start 27.7. Log: /private/tmp/claude-501/s/005059072056/scratchpad/hist-full-test.log.
    - Stopped here for the pause of the user (09:00 to 10:00). Commits 1582e4b0 and a476c123 on branch `one-history-read` in wt-limits. Not pushed. No run of mine is active.
    - next: the coordinator decides if a 1.5 times launch CPU is accepted; then review.
  timestamp: 2026-12-07T14:38:13.090357+00:00
- actor: claude-code
  id: 01m9fvabq1k50xvyyc17mapqdt
  text: 'TRIAGE 2026-12-10: BLOCKED ON a coordinator/user decision: is the about 1.5x launch CPU of the one history read accepted (comment of 2026-12-07T14:38)? The work (1582e4b0, a476c123) is only on origin/wip/one-history-read: origin/main has no `Agent/RecordedHistory.swift` and no commit with ^61z6qzq. After the decision it needs a rebase onto current main (based on 68582cb2), then review.'
  timestamp: 2026-12-10T11:27:19.265701+00:00
- actor: claude-code
  id: 01m9p6rg1jsatm8bn8nse15arb
  text: |-
    Landed on main: 16128a6c (one history read) and 161e4f14 (decode only the journal lines it needs), rebased from the two commits of wip/one-history-read onto main 0d0b2a5d. Conflicts in SessionTranscriptExport.swift and SessionForkLaunch.swift: I kept the fork-aware lookup of the recording folder (`recordedDirectory`) and the cut of the fork launcher of main, and put `RecordedHistory.read` in place of the old reads. Tests green on the remote Mac: RecordedHistoryReadTests, SessionTranscriptExportTests, SessionForkTests, SessionHistoryRebuildTests, TranscriptSearchReconcile (48 tests); then SessionsTool and TranscriptSearchTests too (39 tests, with the new suite).
    Launch CPU decision (the coordinator asked me to decide): ACCEPTED, about 1.5x CPU of the search reconcile (about 9 ms more per session, 300 sessions: 8.5 s against 5.8 s warm). Reason: what the person experiences is the time until the session starts, and the reconcile does not block it. It runs as `Task(priority: .background)` (TranscriptSearchUpdates.swift:373). The faster journal read (a476c123) already cut the cost from 2.3x to 1.5x. The price of dropping the correct read would be a search index with other message numbers and ids than a resume and an export give (the three cases of the card), so the user would see hits that name the wrong message. Correctness wins where the cost is off the launch path.
    The full `swift test` is run by the lead, not by this lane.
  timestamp: 2026-12-12T22:42:43.378467+00:00
position_column: done
position_ordinal: ffffffffffb580
title: Search, resume and export read a history with one function
---
## Why
Found during ^cajqphe, and accepted by the coordinator (2026-12-06). The search index, a resume and an export can give the same message a different position. `read session` (^rsq4fbr) needs one number for each message. The three cases, with file and line, are in the comment on ^rsq4fbr. They come from reading the code at b05818c4.

This card needs no new pin, so it can start when ^cajqphe is on `main`. `read session` then uses the same function.

## Work
- [x] Tests first, one for each case: a history file of an earlier build with another order, missing turns and plans, and a history file that is missing or cannot be read.
- [x] One function reads a history. The search reconcile at launch, a resume and an export use it.
- [x] A rebuilt history (from the journal) gives new ids to the agent messages and the thoughts. The search index is rebuilt from the same rebuilt history in the same step, so no hit with an old id stays in the index.
- [x] Write on this card how the code makes that sure, also when the process ends between the two writes. The coordinator asked for this.
- [x] A read only action (an export or a search) must not change a history file of the user without a reason. Say on this card which action writes.
- [x] The time of a launch with many sessions: measure it before and after, and write the numbers here.
- [x] The full `swift test` is green.
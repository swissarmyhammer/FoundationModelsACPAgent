---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m96yrr6rvtx6xpgm0p303m54
  text: |-
    Answer of FoundationModelsACP (coordinator, 2026-12-06): only two entries have no wire id: an unknown session update, and a plan update with unknown content and no `planId`. A `.userMessage` and a `.sessionMessage` always have a wire id. So no date loses its key, and the item about `EntryDateRecord` needs no other solution.
    In the code, do not use `!`. When `searchHitID` is nil for such an entry, record a fault that names the entry by its kind and position, with no content of the message. Then a later change of that rule is not silent. Test this path.
  timestamp: 2026-12-07T00:34:26.648212+00:00
- actor: claude-code
  id: 01m96zss8akbtdxcct1y755hvn
  text: |-
    The target is now FoundationModelsACP cfd3791 (it holds 1a0aa1c and ^se7nb6a). Facts of the coordinator (2026-12-06); that session did not build our package against it. ^cajqphe is on our `main` (7f5304ac).

    **Waits for:** a commit of FoundationModelsACPClient. It does not build with this pin until its `TerminalEntry.swift:63` changes. The coordinator has that corrected and sends the id.

    **The updates of one entry (`transcriptUpdates`).** Each entry gives one update, except a terminal. A terminal gives, together and in this order:
    1. One `terminal_update` with the command, cwd, size, capabilities and `_meta`. Its `output` is a snapshot with the FIRST chunk.
    2. One `terminal_output_chunk` for each later chunk: the same bytes and limits as it arrived, no empty chunk, no `_meta`.
    3. One `terminal_update` with ONLY the exit status, when there is one.
    With no chunk or one chunk there is only update 1, with the exit status in it, as before. Update 1 replaces the output, so `currentUpdates(of:)` does not double the output, but only if all of them are sent in order.

    **Work**
    - [ ] Source break: `AccumulatedTerminal.output` is `TerminalOutputBytes`, not `Data` (`count`, `data(in:)`, `data()`, `chunkRanges`, `fileURL`). `outputText` gives all of the text.
    - [ ] DATA LOSS TRAP, it compiles: `SessionHistory.write` must use `try storableTranscriptUpdates()` and NOT `transcriptUpdates`. With a missing output file, `transcriptUpdates` gives one line of text in its place, and a write would replace a good stored output. The other function throws. Look for each other place that writes a history (fork, export, merge, import). Test: the output file is missing, and the stored history does not change.
    - [ ] Test the real updates of a terminal: zero, one and more chunks, with and without an exit status, through a resume, a fork and a replay. Check that the output is complete, in order and not doubled.
    - [ ] The search text and the Markdown export of a terminal whose write failed (`AccumulatedTerminal.outputFailure`) end with a line that tells it, with no path.

    **Terminal output in a file is opt-in. Do it as its own step, after the pin move**
    - `SessionMergeEngine(terminalOutputFile: { _ in try ToolOutputFile.create(in: folder, named: "terminal").url })`, and the same argument on `init(replaying:terminalOutputFile:)`. Each call must give a new file.
    - The folder is the one of the card "The agent gives each session a local folder for large tool outputs": `<local>/projects/<project key>/tool-output/<session ULID>/`.
    - The engine deletes a file when no copy uses it. Keep the folder until the last engine and the last entry of the session are gone.
    - [ ] Memory: `EntryUpdates.pairs` makes an engine in memory from all updates, and `transcriptUpdates` has all output as base64. So a replay or a write still has all output in memory for that time. A file removes only the permanent memory. Measure the 123 MB case, and write here if that is enough.
  timestamp: 2026-12-07T00:52:29.066823+00:00
- actor: claude-code
  id: 01m9715ytvh4w2vdazfgvgx5da
  text: 'Accepted by the coordinator (2026-12-06): this move is its own step, after the common move (^85vyvwt). The blocker is gone: FoundationModelsACPClient 35b2dd0 builds with FoundationModelsACP cfd3791 (970 tests there). Move the two together. The `read session` port of Multitool (^rsq4fbr) needs `searchHitID` as `String?`, so it comes with or after this step, not with the common move.'
  timestamp: 2026-12-07T01:16:36.571315+00:00
- actor: claude-code
  id: 01m9730ew20c91pcqn6ry5fjba
  text: Take exactly cfd3791, NOT the head (coordinator, 2026-12-06). FoundationModelsACP `main` f7fc2aa has the search branch (one item for each message). It is a source break and belongs to step 3 with the registry (^zjbkcwk). With our old registry, an uncut long entry would lose its end in the embedding. So a `swift package update` is wrong for this step.
  timestamp: 2026-12-07T01:48:33.538143+00:00
- actor: claude-code
  id: 01m98c5dws6k2pmnh7scnzvrhy
  text: |-
    Facts of the move to cfd3791 (step 2):
    - Entries with no wire id (`.unidentified`): an unknown session update, and a plan update with no `planId`. In cfd3791 this is true also for a plan WITH items: `SessionMergeEngine` gives `.unidentified` to each plan with no `planId`, and `SessionSearchChunker` makes a chunk of kind `plan` for a plan with items. An unknown update gives no chunk.
    - So a search hit can come from a plan with no `planId`. Its hit has `entryID == ""`, the same as a session hit (decision of the coordinator for this step: keep `""`; the change to `nil` comes with ^rsq4fbr when `SessionSearchHit.entryID` is `String?`).
    - No interpolation, `String(describing:)` or log of a `SessionEntry.ID` is in Sources (search of the `\(…)` forms with entry ids). Nothing to change.
    - The Markdown export and the search text are made by FoundationModelsACP (`SessionMarkdown.render`, `SessionSearchChunker`) from our retained history. The line of a failed output write comes from `AccumulatedTerminal.outputText`; our tests check it through our path.
    - Not done in this step: the measure of the index size without `maximumToolTextLength` (one real session copy in a temporary home). The terminal output in files is opt-in and its own later step, as the card says.
  timestamp: 2026-12-07T13:47:47.993558+00:00
- actor: claude-code
  id: 01m98dba86avw88xskb1ksdv58
  text: |-
    ### implement — changed
    - evidence: commit 492ef271 on the branch 576ppjf-acp-pin (from 1310adb9). Not pushed. Files: Agent/EntryDateRecord.swift, Agent/SessionHistory.swift, Search/TranscriptSearchItem.swift, and the tests (SessionHistoryTests, EntryDateRecordTests, TranscriptSearchItemTests, TranscriptSearchTests, TranscriptSearchReadableSnippetTests, SessionTranscriptExportTests, Support/FailedTerminalOutput.swift).
    - pins: FoundationModelsACP cfd3791, FoundationModelsACPClient 35b2dd0, swift-sdk 0286fc2. No other pin moved.
    - `SessionHistoryFile.write` uses `storableTranscriptUpdates()`. It is the only place that writes a history; fork, import and the end of a prompt go through it. RED: without the change, the write of a history whose output file is missing did not throw and replaced the file.
    - An entry with no wire id gets no date record and a fault in the log (kind and position, no content). Search items: no range for such an entry, and an old `position:<n>` id reads with no range.
    - open: the measurement of the index size without `maximumToolTextLength`; the opt-in terminal output files (their own later step).

    ### test — green
    - evidence: one full `swift test` of 68582cb2 with the watcher: 3383 tests in 364 suites, 0 failures, 0 stops, 0 warnings, 2 planned known issues. Log: /private/tmp/claude-501/s/005059072056/scratchpad/s2-full.log.
    - next: review.
  timestamp: 2026-12-07T14:08:29.446410+00:00
- actor: claude-code
  id: 01m9fvaekvmj5dg7y3n4mb9ev6
  text: 'TRIAGE 2026-12-10: DONE — 492ef271 on origin/main ("FoundationModelsACP cfd3791, with an entry id that can have no text form (^576ppjf)"); the pins have moved again since then (step 3, the family mains).'
  timestamp: 2026-12-10T11:27:22.235033+00:00
position_column: done
position_ordinal: ffffffffb180
title: Move the FoundationModelsACP pin to 1a0aa1c or later
---
## Why
Our pin is ff5a26ac. `read session` (^rsq4fbr) and the `checkId` of a rule denial (^rvkztte) need a newer one. The facts come from the coordinator (2026-12-06). That session did not build our package against it.

## Waits for
- ^cajqphe on `main`.
- The search item change (FoundationModelsACP 501af55) must not be in the commit that we take. It comes later with ^zjbkcwk.

## Changes that break the build
- [ ] `SessionEntry.ID.searchHitID` is `String?`: an entry with no wire id has no text id, and `SessionEntry.ID(searchHitID: "position:7")` gives nil. `Agent/EntryDateRecord.swift:72` and `Search/TranscriptSearchItem.swift:281` must unwrap it. Tests also use it: `TranscriptSearchItemTests.swift:150`, `TranscriptSearchReadableSnippetTests.swift:161` and `TranscriptSearchTests.swift:553`.

## Changes that compile and can be wrong
- [ ] `SessionEntry.ID` has no `description` of its own now. A text such as `"\(id)"` still compiles and gives another text. Look for each interpolation, `String(describing:)` and log of an entry id, and use `searchHitID`.
- [ ] `EntryDateRecord` keeps the date of a user message by its text id. Can a user message or a session message have no wire id? If yes, its date has no key any more and is lost after a resume. Write a test, and find a solution before the move.
- [ ] `TranscriptSearchItem.swift:309` reads stored ids. An index from before can hold `position:<n>`. Test that such an item does not make the index fail and does not give a wrong hit.
- [ ] `TranscriptSearchCandidate.swift:85` has `?? ""`. A hit with no entry id must not look like a hit with an empty id. Look at what `SessionSearchHit` allows.

## Other changes since our pin
- The values of `SessionUpdateBufferLimits` are `Int?`, with no limit as the default (8ad82ee).
- `SessionSearchChunker.maximumToolTextLength` is removed: a large tool output gives more chunks, so the index gets larger. Measure it with one real session copy in a temporary home.
- The title of an imported tool call is the full text on one line.
- `HTTPServerTransport.maximumBodyBytes` has no default (d544d3b). We do not use this type.
- `AccumulatedTerminal.undecodableOutputCount` is new.
- `SAH.RuleDenial.checkId` is new (fa35953): do ^rvkztte in the same move. It also needs Extras d66db41. Take no newer Extras before the coordinator says so.

## Work
- [ ] The full `swift test` is green, with zero warnings. The registry stays at 6514a953.
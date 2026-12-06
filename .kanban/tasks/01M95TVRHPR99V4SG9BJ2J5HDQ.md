---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m95tx0erx8va3hep40fts3ty
  text: |-
    Research done. The coordinator stopped the code change: the Router removal of `TranscriptEvent.merged(under:)` was intended, and the user must decide if Router gives a whole-tree read back. No file in the worktree is changed. Nothing is committed.

    Router facts (origin/main 9b43e9f2): `528528cb` (^nj8gy1e) "remove the merged transcript view" removes the merged view; a session transcript file type replaces it. `c06d6d91` (^h4c9efd) reads a session transcript in file order, not seq order. `23787cfa` (^z11538j) adds `id: ULID?` and removes `seq`. Thus the merge break starts at 528528cb, before 23787cfa.

    Callers of the removed Router API in this package (grep of Sources and Tests on origin/main 1c2d7503):
    - `merged(under:)`, Sources: `Agent/SessionHistory.swift:839`, `Agent/SessionHistory.swift:896`, `Agent/SessionResumeOpenCalls.swift:184`, `Transcripts/TranscriptStore.swift:235`.
    - `merged(under:)`, Tests: `Support/ResumeSessionFixture.swift:344`.
    - `.seq` reads: `TranscriptStoreTests.swift:468-469`, `TranscriptFidelityTests.swift:202-203`.
    - `seq:` argument in a `TranscriptEvent` init: `SessionHistoryRebuildTests.swift:861` (not on the card before; also a compile break).
    - JSON fixtures that write a `"seq"` key (decode only; an extra key is possibly ignored, check after the decision): `TranscriptEntryMappingTests.swift:38` and `:115` (asserts `seq == 7` in the entry value), `RecordedSessionTranscriptReaderTests.swift:151-153`.
    - Doc comments that say `(ts, seq)` order: `TranscriptStore.swift` (two), `RecordedSessionTranscriptReader.swift`, `TranscriptRecordingFixtures.swift`, `TranscriptEntryMappingTests.swift`, `TranscriptStoreTests.swift:466`, `RestoreChatTemplateTests.swift`.

    ### implement — stuck
    - evidence: blocked on the Router decision about a whole-tree read
    - next: the user decides if Router gives a whole-tree read back; then adapt the callers above.
  timestamp: 2026-12-06T14:07:37.432421+00:00
position_column: doing
position_ordinal: '8480'
title: 'Adapt to Router 23787cfa: TranscriptEvent.merged and seq are gone (build fault on main)'
---
## Fault
FoundationModelsRouter 23787cfa (`feat(recording)!: give each transcript event a ULID id and remove seq`, ^z11538j; Router main 9b43e9f2) is a breaking change. A fresh resolve of FoundationModelsACPAgent main (1c2d7503) does not compile: it calls `TranscriptEvent.merged(under:)`, which Router no longer has. Reported by testudoapp-4e: Testudo IntegrationTests do not compile.

## Uses in this package
- `Sources/FoundationModelsACPAgent/Transcripts/TranscriptStore.swift:235` `TranscriptEvent.merged(under:)`
- `Sources/FoundationModelsACPAgent/Agent/SessionHistory.swift:839`, `:896` `TranscriptEvent.merged(under:)`
- Tests that read `seq`: `TranscriptStoreTests.swift:468-469`, `TranscriptFidelityTests.swift:202-203`.

## Change
- [ ] Read the Router change (23787cfa and the commits near it) and find the replacement of `merged(under:)`. The new rule: the order of events in a file is the line order; `id: ULID?` gives no order; an old line decodes with `id == nil`.
- [ ] Adapt each call. Keep the order that the merge gave before (if Router has no replacement, agree a fix with the Router session; do not edit Router).
- [ ] Adapt the tests that read `seq` to the line order or to `id`.
- [ ] Resolve all family packages to their main heads (Router 9b43e9f2 or newer).
- [ ] `swift build --build-tests` has zero warnings. The full `swift test` is green.

## Notify
Send the sha on main to the session testudoapp-4e. #bug
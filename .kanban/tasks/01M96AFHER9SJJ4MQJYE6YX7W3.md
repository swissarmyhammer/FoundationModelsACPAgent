---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m96kp4d4r71h03jfybrcy35e
  text: |-
    ### implement — changed
    - evidence: commit b16fe7ba on the local branch `e6yx7w3-unused-parts` (from 7d5ea39b), 6 files, 6 lines added and 42 removed.
    - All five parts are unused and removed. None is public, and TestudoApp does not name their types. `PromptExecution` is not Equatable and not Codable, so no synthesized code read its two properties. Tests only gave `sessionId` to its init; these two arguments are removed.
    - `matches(_:)`: only the overload for `ExternalSessionSummary` is unused. The overload for `ExternalSessionIndexEntry` stays, because the index uses it. The private `matches(cwdPath:projectKey:)` had one caller left, so its body is now in the overload that stays.
    - `swift build --build-tests`: "Build complete!", zero warnings from `Sources/` and `Tests/`. The log has warnings from dependencies and from the package cache.
    - `swift test --skip-build` with a filter for the changed areas: 273 tests in 32 suites passed.
    - `swift format lint -s`: no finding on a changed line. Two `LineLength` findings are on older lines, in `SessionHistory.swift` and `ExternalSessionIndexSupport.swift`.
    - `periphery` on the new index: no unused declaration. It reports only unused parameters, which the review rule drops.
    - next: merge the branch into main, run the full `swift test` in the main tree, then review.
  timestamp: 2026-12-06T21:20:46.500367+00:00
- actor: claude-code
  id: 01m96sn3gqtewathq3bnetpk1y
  text: |-
    ### review — clean
    - scope: `review sha 31e4434b~1..31e4434b`.
    - evidence: 0 findings (14 parts attempted, 0 failed; 6 files reviewed, 0 refuted). The full `swift test` is green (3278 tests in 352 suites, 0 failures, 2 known issues on purpose; the result is from the coordinator).
    - next: none. The card is in `done`.
  timestamp: 2026-12-06T23:05:04.279007+00:00
- actor: claude-code
  id: 01m96spc1qcw7n798x1032k4cb
  text: |-
    ### finish iteration 1 — clean
    - implement: changed — 6 files, five unused parts removed
    - test: green — full swift test, 3278 tests in 352 suites, 0 failures
    - commit: 31e4434b (pushed)
    - review: clean — 0 findings; task in done
  timestamp: 2026-12-06T23:05:45.783306+00:00
position_column: done
position_ordinal: ffffffef80
title: Remove five unused parts that periphery finds in older code
---
## What
Found during ^1ca1qaz (2026-12-06) with `periphery`, the tool of the review rule `code-hygiene/dead-code-swift`. The files are in `Sources/FoundationModelsACPAgent`:
- `Agent/PromptExecution.swift`: `sessionId` and `parentSessionId`
- `Agent/SessionHistory.swift`: `exists(in:)`
- `Doctor/ProfileDoctor.swift`: `describe(_:)`
- `Import/ExternalSessionIndexSupport.swift`: `matches(_:)`

## Work
- [x] Look at each one: is it really unused, also in the tests, in `acp-agent` and in the hosts (TestudoApp) if it is public?
- [x] Remove each one that is unused. If one is used in a way that `periphery` does not see, write the reason on this card.
- [x] The full `swift test` is green, with zero build warnings.
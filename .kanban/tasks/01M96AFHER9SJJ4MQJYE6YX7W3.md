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
position_column: doing
position_ordinal: '8280'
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
- [ ] The full `swift test` is green, with zero build warnings.
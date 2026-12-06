---
comments:
- actor: wballard
  id: 01m933737qk8jke1z4arvx9ptt
  text: |-
    The new test passed before the change: the `@unknown default` arm already dropped the event with a debug line. The only fault was the warning "switch must be exhaustive" in `ACPEventTranslator.project(_:)`. No other switch in this package fails on the new mains.

    ### implement — changed
    - evidence: swift build --build-tests: Build complete, no source warning. swift test --filter ACPEventTranslatorTests: 39 tests passed. Files: Sources/FoundationModelsACPAgent/Agent/ACPEventTranslator.swift, Tests/FoundationModelsACPAgentTests/ACPEventTranslatorTests.swift
    - next: review
  timestamp: 2026-12-05T12:35:13.271715+00:00
- actor: claude-code
  id: 01m96sn9w0rx8w76w1f7wb0w1r
  text: |-
    ### review — clean
    - scope: `review sha 306ff789~1..306ff789`.
    - evidence: 0 findings (7 parts attempted, 0 failed; 2 files reviewed, 0 refuted). The full `swift test` is green (3278 tests in 352 suites, 0 failures, 2 known issues on purpose; the result is from the coordinator).
    - The present code is newer: commit 526b335b (^f5wavj1) replaced this arm with the real relay, and replaced the test with `RuleDenialRelayTests`. This review did not include that commit.
    - next: none. The card is in `done`.
  timestamp: 2026-12-06T23:05:10.784244+00:00
position_column: done
position_ordinal: fffffff080
title: The translator names the rule denial event of Router
---
## Fault
FoundationModelsRouter 7bc06f96 added `SessionEvent.ruleDenied(OperationEvent)` (ROUTER-7). FoundationModelsExtras 43c8e11 added `OperationEventKind.ruleDenial` (EXTRAS-1). On these mains, `swift build --build-tests` gives one warning: "switch must be exhaustive" in `ACPEventTranslator.project(_:)`. The `@unknown default` arm catches the new case.

## Change
- [x] Add a `.ruleDenied` arm to `ACPEventTranslator.project(_:)`. The arm sends nothing to the wire and does not change the session state (never needsInput, D64). The real relay is ACPA-2.
- [x] Add a unit test: a rule denial sends no wire message.
- [x] `swift build --build-tests` has zero warnings. The translator tests pass.

#bug
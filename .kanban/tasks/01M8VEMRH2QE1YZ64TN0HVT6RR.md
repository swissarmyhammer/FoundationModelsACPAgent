---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8vf04kyj5sn90bq3dvq3cpv
  text: |-
    Research:
    - Router (RoutedSessionActorGenerationCalls) sends `.generationCall` itself. It reads the CUMULATIVE `usageTokenCounts()` of the backend at each tool-call open and at the end of the attempt. The difference to the ledger is the usage of one call. `ScriptedSessionBackend` gives a constant (1, 1), so the difference is always zero: no `.generationCall`, and the submission usage is (0, 0).
    - Thus `SubmissionEnd.usage` of a scripted turn is present, but its `contextFill` is 0 (usageState = measured(0, 0)). `PromptContextUsage.tokens(atFill: 0)` gives nil, and no window is known: no `usage_update`.
    - The window is not a value of the backend. Router computes fill = (tokensIn + tokensOut) / contextTokens of the session. For a stub slot, contextTokens comes from `StubMetadata.window` = 32768 (EchoModel.swift).
    - Plan: the backend keeps a cumulative usage. Each generation call (a call that ends at a tool call, and the last call of a pass) adds input = the character count of the transcript when the call starts, output = the count that the call added. The count is `CharacterCountTokenCounter.content(of:)`, the same counter as the scripted slot, so the breakdown parts match `used`.
    - The breakdown (7e71a17) reads `ConfigOptions.handle(...).tokenCounter` and the Router transcript. That works for any session, so a scripted turn gets it when a meter goes out.
  timestamp: 2026-12-02T13:27:12.766613+00:00
- actor: claude-code
  id: 01m8vfbvmhzc4a0sj3t0kwj0ng
  text: |-
    Implementation landed (not committed yet):
    - ScriptedSessionBackend keeps a summed usage. The `.prompt` entry and each `.toolOutput` entry start a generation call (input = the character count of the transcript then). Each `.toolCalls` entry and the `.response` entry end a call (output = what the call added). `usageTokenCounts()` reports the sum, so Router sends one `.generationCall` for each call.
    - The window is the stub window, `StubMetadata.window` = 32768 tokens. The fill is a real count: the characters that the model reads, the counter of the scripted slot.
    - New tests: ScriptedUsageUpdateTests (5). RED: all 5 failed (no usage_update; constant usage). GREEN: all 5 pass. The tool turn has `other` = 0 in the breakdown, so `used` is the context of the last call, not the sum of two calls.
    - The breakdown goes out for a scripted turn: HookLayeredLLMContainer forwards the CharacterCountTokenCounter of the scripted container.
  timestamp: 2026-12-02T13:33:36.785511+00:00
- actor: claude-code
  id: 01m8vfsr38rrqzh75q470j0t4a
  text: |-
    ### implement — changed
    - evidence: commit c1618d3 (not pushed). Files: Sources/FoundationModelsACPAgent/Configuration/ScriptedSessionBackend.swift, Tests/FoundationModelsACPAgentTests/ScriptedUsageUpdateTests.swift (new, 5 tests), CancellationTests.swift, PromptExecutionTests.swift, PromptFollowUpTests.swift (the update order now has `usageUpdate` between the turn-usage `agentMessage` and the `idle` `stateUpdate`).
    - full `swift test`: 3082 tests in 329 suites passed, 1 known issue (the intentional withKnownIssue in HarnessSmokeTests).
    - window: StubMetadata.window = 32768 tokens. fill: the real character count of the transcript after the last call.
    - breakdown: goes out for a scripted turn; parts add up to used; `other` = 0 for a tool turn.
    - next: /review.
  timestamp: 2026-12-02T13:41:11.912024+00:00
- actor: claude-code
  id: 01m8vg39v6qramd15e6910qevf
  text: |-
    ### review — findings
    - evidence: review sha 3103084~1..3103084: engine counts findings 1, confirmed 1, refuted 1. The caller-requested check added 1 item. Open items: ScriptedUsageUpdateTests.swift:148, ScriptedUsageUpdateTests.swift:141.
    - checked: The new `.usageUpdate` in CancellationTests.swift, PromptExecutionTests.swift and PromptFollowUpTests.swift is correct. SessionProjector sends the turn-usage `agent_message`, then the `usage_update`, then the `idle` state. These expectations do not hide a defect.
    - next: Correct the two test items. Then run `swift test` and review again.
  timestamp: 2026-12-02T13:46:24.998048+00:00
- actor: claude-code
  id: 01m8vg67wga4mz84djb9ffa02p
  text: |-
    ### implement — changed
    - evidence: ScriptedUsageUpdateTests: the text turn test requires the breakdown, and checks other == 0, messages > 0 and the sum. The tool turn test checks used(tool) == used(text) + toolCalls + toolOutput, with toolCalls > 0 and toolOutput > 0, and other == 0. A used that summed the two calls would fail it. Focused: 5 passed, 0 failed.
    - next: commit, full swift test, push.
  timestamp: 2026-12-02T13:48:01.296875+00:00
depends_on:
- 01M8VDKGZ3BQRYFS8NA0DRQPGB
position_column: done
position_ordinal: ffffffd180
title: The scripted backend sends a usage_update (stub context use for Testudo D228)
---
Request from the Testudo coordinator. It blocks a Testudo UI test of the context use (D228).

## Problem
The stub model sends no `usage_update`. `PromptTally.usageUpdate` needs `PromptContextUsage.windowTokens`. Only the `.generationCall` event of `RoutedSessionActor` (FoundationModelsRouter) sets it. `ScriptedSessionBackend` (Sources/FoundationModelsACPAgent/Configuration/ScriptedSessionBackend.swift) never sends that event.

## Do
- Make the scripted backend send a `.generationCall` with a context fill for each turn: a fixed, plausible window and fill.
- When the breakdown card (01M8VDKGZ3BQRYFS8NA0DRQPGB) is done, make sure the stub turn also sends the breakdown.

## Tests
- A scripted turn sends a `usage_update` with `size` and `used`.
- A scripted turn sends the breakdown, and its parts add up to `used`.

## Done
Push when `swift test` is green. Send the sha to the Testudo coordinator.
#d228 #scripted #feature

## Review Findings (2026-12-02 07:41)

> Scope: `review sha 3103084~1..3103084` — reviewed the diffs only — lines this change added or modified. 5 file(s) reviewed, 2 not reviewed.

> 2 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 2 file(s)

- [x] `Tests/FoundationModelsACPAgentTests/ScriptedUsageUpdateTests.swift:148` `test-integrity/no-test-cheating` — The test `theUsedOfAToolTurnIsTheContextOfItsLastCall` does not check its name's property. It asserts only that the breakdown's `other` part is zero, and never compares `used` to the context after the last generation call. A wrong `used` (for example, the sum of both calls) would still pass, so the test proves less than its name and doc comment claim. Assert the property the name states. Compare `Double(usage.used)` with the character count of the transcript after the last call, or with the `used` of a text-only turn of the same content. Keep the `other == 0` check as a second assertion, or move it into its own test.
- [x] `Tests/FoundationModelsACPAgentTests/ScriptedUsageUpdateTests.swift:141` `test-integrity/no-test-cheating` (the caller asked for this check; the same cause as the item above) — The test `thePartsOfTheBreakdownOfAScriptedTurnAddUpToUsed` is always true when the update has a breakdown. `ContextBreakdown` sets the `other` part to `used - transcriptTokens` and does not clamp it, so the parts always add up to `used`. The test fails only when the breakdown is missing. Assert that the `other` part of the text turn is zero, so that the parts of the transcript alone add up to `used`. Keep a separate `#require` that the breakdown is present.
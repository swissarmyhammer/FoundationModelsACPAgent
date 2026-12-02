---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8vdrqjq9nae7m2ya7nakd6q
  text: |-
    Research done.
    - Correction from the Testudo coordinator: the key is nested, `_meta = {"sah": {"contextBreakdown": [{"part", "tokens"}]}}`. The parts, in order: systemPrompt, toolDefinitions, agentInstructions, messages, toolCalls, toolOutput, attachments, other. Leave `attachments` out when it cannot be counted apart from messages.
    - Attachments cannot be counted apart: `PromptContent.modelPrompt` folds each resource link and each embedded resource into the one text of the prompt, and the agent consumes no image. So the transcript holds no attachment segment. The breakdown sends no `attachments` part.
    - The projector does not hold the token counter. `SessionProjector.Prompt` and `Source` hold no counter. The agent (`RoutedACPAgent.registerSession`) makes the projector, and the entry (`ActiveSession`) holds the current Router session and the slot: `ConfigOptions.handle(for: entry.selectedSlot, of: residentProfile).tokenCounter`. Plan: give the projector a closure that measures the breakdown; the projector calls it once at the end of a prompt and at the end of a run, only when a usage update goes out.
    - `InstructionsAssembler.assemble` joins the sections. `AssembledInstructions` must also give the agent sections (preloaded skill bodies, user AGENTS.md, project documents). A nested session does not use the assembler (its instructions are the style preamble and its agent body, `AgentsComposition`), so it has no agent sections.
    - The MLX counter renders the instructions entry as the system message and its tool definitions as tool specifications (`TranscriptChatMessages`). So the telescoping removal works on the real counter.
  timestamp: 2026-12-02T13:05:41.463306+00:00
- actor: claude-code
  id: 01m8ve65qds38j2gx25ygt18bg
  text: |-
    Implementation landed (not committed yet).
    - Key: `UsageUpdate.meta = {"sah": {"contextBreakdown": [{"part", "tokens"}, ...]}}`. Parts, in this order: systemPrompt, toolDefinitions, agentInstructions, messages, toolCalls, toolOutput, other. No `attachments` part (see the research comment).
    - `ContextBreakdown` (Agent/ContextBreakdown.swift) measures by removal on the transcript: whole, then no tool definitions, then no tool outputs, then no tool calls, then no instructions entry. The tool outputs go before the tool calls, so no transcript in the measure holds an output with no call. agentInstructions = the sum of the counts of the agent sections, at most the instructions cost; systemPrompt = the rest. other = used - whole, signed.
    - `AssembledInstructions.agentSections` gives the preloaded skill bodies, the user AGENTS.md and the project documents. `SessionComposition`, `SessionBuild` and `ActiveSession` carry them as `agentInstructionSections`. A nested session has none.
    - `SessionProjector` takes a `contextBreakdown` closure. `contextUsage(of:)` calls it once at the end of a prompt and at the end of a run, only when a meter goes out. `CompactionReporter` is not changed, so the compaction usage update has no key.
    - `RoutedACPAgent.contextBreakdown(of:)` (Agent/SessionContextBreakdown.swift) reads the entry on the actor (Router session, slot counter, sections), then counts away from the actor. A count that throws logs a warning and gives nil, so the update has no key.
    - Known limit: a nested session uses the slot of its parent for the counter (the same rule as its model name in `registerSession`).
    - Focused tests: 61 passed in 4 suites (ContextBreakdownTests, ContextBreakdownProjectionTests, SessionContextBreakdownTests, InstructionsAssemblerTests).
  timestamp: 2026-12-02T13:13:01.933435+00:00
- actor: claude-code
  id: 01m8veph9vaafcj22t1atge5d3
  text: |-
    ### implement — changed
    - evidence: commit 3e1a512 (not pushed). Full `swift test`: 3077 tests in 328 suites passed, 0 failed, 1 known issue that was there before (HarnessSmokeTests withKnownIssue). Focused: 61 passed. Files: Agent/ContextBreakdown.swift, Agent/SessionContextBreakdown.swift, SessionProjector.swift, SessionBuild.swift, SessionSetup.swift, SessionResume.swift, InstructionsAssembler.swift; tests ContextBreakdownTests, ContextBreakdownProjectionTests, SessionContextBreakdownTests, InstructionsAssemblerTests, ProjectionTestSupport.
    - note: the card says "Push when green"; the requester said do not push. Not pushed.
    - next: /review
  timestamp: 2026-12-02T13:21:58.075471+00:00
- actor: claude-code
  id: 01m8vf424pgktg0j3xf21cpk5v
  text: |-
    ### review — findings
    - evidence: review sha 7e71a17~1..7e71a17; 2 findings (2 confirmed, 2 refuted) — Tests/FoundationModelsACPAgentTests/ContextBreakdownProjectionTests.swift:129, Tests/FoundationModelsACPAgentTests/InstructionsAssemblerTests.swift:602
    - next: Correct the two test findings. Then do a new review.
  timestamp: 2026-12-02T13:29:21.302785+00:00
- actor: claude-code
  id: 01m8vfamr5z6atff180ecya669
  text: |-
    ### implement — changed
    - evidence: ContextBreakdownProjectionTests: the prompt test and the run test now check the known count of each part (`expectedTokens`: messages = the prompt length, other = used − messages, the rest 0) and the sum. InstructionsAssemblerTests.eachAgentSectionIsAPartOfTheText: checks that there is 1 agent section. Focused: ContextBreakdownProjectionTests 4 passed, InstructionsAssemblerTests passed.
    - note: the correct sha of the feature commit is 7e71a17 (3e1a512 was the sha before the amend).
    - next: commit, full swift test, push.
  timestamp: 2026-12-02T13:32:56.965873+00:00
position_column: done
position_ordinal: ffffffd080
title: Context breakdown in the usage update (_meta.sah.contextBreakdown)
---
Request from the Testudo coordinator (Testudo D228, bingo row "Context usage meter and breakdown").

## Goal
Add to the ACP `usage_update` the token count of each part of the context, as `_meta.sah.contextBreakdown: [{part, tokens}]`.

## Rules
- Count each part with the same tokenizer as the `used` total. The parts must add up to `used`.
- Put what you cannot count in an `other` part.
- Parts: system prompt, tool definitions, agent and skill instructions, messages, tool output, files and attachments.

## Where
- `PromptTally.usageUpdate` (Sources/FoundationModelsACPAgent/Agent/PromptTally.swift) builds the update.
- `CompactionReporter` sends a second `usage_update`.

## Tests
- The count of each part.
- The sum of the parts is equal to `used`.

## Done
Push when `swift test` is green. Send the sha and the final key names to the Testudo coordinator.
#d228 #feature #acp

## Review Findings (2026-12-02 07:22)

> Scope: `review sha 7e71a17~1..7e71a17` — reviewed the diffs only — lines this change added or modified. 12 file(s) reviewed, 8 not reviewed.

> 8 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 8 file(s)

- [x] `Tests/FoundationModelsACPAgentTests/ContextBreakdownProjectionTests.swift:129` `test-integrity/no-test-cheating` — The test thePartsOfThePromptBreakdownAddUpToUsed asserts a sum that holds by construction. The part `other` is defined as used minus transcriptTokens, so the parts always add up to used, even when a measured count is wrong. A broken breakdown cannot make this assertion fail. The test therefore proves nothing about the counts it claims to check. Keep the sum check, but add assertions on the values. For example, use a counter with known per-entry counts (as ContextBreakdownTests does with a fixed counter) and assert the `messages`, `toolOutput`, and `systemPrompt` tokens equal the expected counts. Assert `other` separately as the signed difference. The test should fail if one part is miscounted.
- [x] `Tests/FoundationModelsACPAgentTests/InstructionsAssemblerTests.swift:602` `test-integrity/no-test-cheating` — The assertion uses allSatisfy on assembled.agentSections. For an empty array, allSatisfy returns true, so the test passes when no agent section is produced. The test writes a root AGENTS.md, so at least one section must exist. The test does not check that. This is a weakened assertion, and it can pass when the feature is broken. The sibling test theAgentSectionsAreTheSkillBodiesAndTheAgentsDocuments checks the count, but this one does not. Add a non-empty check before the containment check, for example `#expect(!assembled.agentSections.isEmpty)` together with the allSatisfy assertion, or assert the expected count as theAgentSectionsAreTheSkillBodiesAndTheAgentsDocuments does.

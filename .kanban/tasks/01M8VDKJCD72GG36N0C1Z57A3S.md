---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8vdr6bj9x9ghhn7bzaa2jfs
  text: |-
    ### review — findings
    - evidence: review sha 2574622~1..2574622 — 1 finding (1 confirmed, 1 refuted). Tests/FoundationModelsACPAgentTests/StatusBarSettingTests.swift:64 (swift/optionals). No validator matched Sources/FoundationModelsACPAgent/Resources/builtin.config.yaml, so the review did not examine it.
    - next: Fix the open finding in the "Review Findings" section. Then run the review again.
  timestamp: 2026-12-02T13:05:23.826022+00:00
- actor: claude-code
  id: 01m8vet0y5eg22d7k24gr362ww
  text: |-
    ### implement — changed
    - evidence: StatusBarSettingTests.swift: the guard is replaced with `try #require(Self.object(...))` for the statusbar object and for the directory module. A small `object(_:)` helper reads the fields of a JSONValue object. `swift test --filter StatusBarSettingTests`: 6 passed, 0 failed.
    - next: commit, then complete the card.
  timestamp: 2026-12-02T13:23:52.389415+00:00
position_column: done
position_ordinal: ffffffcf80
title: 'Review 2574622: the statusbar settings section (Testudo D228)'
---
A Testudo subagent pushed commit 2574622 (`feat(settings): the statusbar section, with the schema of statusline`) with no card and no review on this board.

## Do
- Run the review on commit 2574622.
- Record the findings on this card.
- Fix the real findings, or make cards for them.
#d228 #settings

## Review Findings (2026-12-02 07:03)

> Scope: `review sha 2574622~1..2574622` — reviewed the diffs only — lines this change added or modified. 5 file(s) reviewed, 1 not reviewed.

> 1 file(s) not reviewed — no validator matched:
> - `Sources/FoundationModelsACPAgent/Resources/builtin.config.yaml` — no validator matches this file

- [x] `Tests/FoundationModelsACPAgentTests/StatusBarSettingTests.swift:64` `swift/optionals` — The test uses a `guard case` with an `else` branch that returns. A test must not use `guard`. The early return ends the test before the assertions at lines 70 and 71 run. The test records an issue at line 67, so it still fails, but the rule requires an assertion that states the intent, not an early return. Replace the guard with an assertion that unwraps the value, for example `let fields = try #require(configuration.statusbar.value.objectFields)` or `guard case .object(let fields) = try #require(Optional(configuration.statusbar.value))`. Then unwrap `fields["directory"]` with `#require` as well, and keep the `#expect` lines after them.

---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffca80
title: Remove the "Off" reasoning effort session level (Router 16988ff)
---
Brief from testudoapp-4f. The user said: "eliminate the 'off' option". FoundationModelsRouter 16988ff7ca2868f5a37067322ae9f474571b7b02 removes the Off session level: `ReasoningEffortLevels.sessionLevelNames` gives only the levels of the model, the public `ReasoningEffortLevels.offLevelName` is removed (`hasOff` stays), and a requested "Off" gives the default level.

## What
- Resolve FoundationModelsRouter at 16988ff or later (`swift package update FoundationModelsRouter`; Package.resolved is gitignored).
- `Tests/FoundationModelsACPAgentTests/ReasoningEffortOptionTests.swift`: the test at line 168-175 expects "Off" as the last value (`ReasoningEffortLevels.offLevelName`). Change it: a model with `hasOff: true` gives only its own levels.
- Remove the Off text from `Sources/FoundationModelsACPAgent/Models/ModelsGraph.swift` (the `sessionLevels` description, line 494), and the doc comments in `Agent/EffortConfigOption.swift:21`, `Models/ModelsGraphTypes.swift:215` and `Settings/SessionReasoningEffortControl.swift:15`.

## Acceptance Criteria
- [ ] The package builds against Router 16988ff or later.
- [ ] No source text or test says that the session levels end with "Off".
- [ ] The effort select of a model with an Off level has no "Off" value.

## Tests
- [ ] `ReasoningEffortOptionTests`: a model with `hasOff: true` gives exactly its levels (`["low", "high"]`), with no "Off".
- [ ] `swift build --build-tests` prints "Build complete!", then the full `swift test --skip-build` is green.

## Workflow
- Use `/tdd` — write failing tests first, then implement to make them pass.
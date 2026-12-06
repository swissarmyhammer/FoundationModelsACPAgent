---
assignees:
- claude-code
position_column: todo
position_ordinal: '9680'
title: Remove five unused parts that periphery finds in older code
---
## What
Found during ^1ca1qaz (2026-12-06) with `periphery`, the tool of the review rule `code-hygiene/dead-code-swift`. The files are in `Sources/FoundationModelsACPAgent`:
- `Agent/PromptExecution.swift`: `sessionId` and `parentSessionId`
- `Agent/SessionHistory.swift`: `exists(in:)`
- `Doctor/ProfileDoctor.swift`: `describe(_:)`
- `Import/ExternalSessionIndexSupport.swift`: `matches(_:)`

## Work
- [ ] Look at each one: is it really unused, also in the tests, in `acp-agent` and in the hosts (TestudoApp) if it is public?
- [ ] Remove each one that is unused. If one is used in a way that `periphery` does not see, write the reason on this card.
- [ ] The full `swift test` is green, with zero build warnings.
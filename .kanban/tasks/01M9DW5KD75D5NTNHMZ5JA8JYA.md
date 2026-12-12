---
assignees:
- claude-code
position_column: done
position_ordinal: ffffffffa980
title: 'Extras step 4: each @Operation of ours states its exposure; the conformance test moves to the group check (a window)'
---
From Extras (2026-12-09): Extras 95c33da on branch `step4` (not on main; merges in the coordinator's window). `@Operation` now REQUIRES `exposure:`; `GraphQLCatalogConformance.problems(tool:endpoint:...)` is REMOVED (move the test to the group check, `GraphQLCatalogGroupConformance`, or delete it). Full list: /tmp/sah-shared/extras-step4-breaks.md, our sections:
A: Sources/FoundationModelsACPAgent/Models/ModelsToolOperations.swift:17, :44, :63, :85, :192, :271, :350 (each `@Operation` states `exposure:`: decide per op `.tool`, `.graphQL` or `.both` by the user's one-mount rule: a model op is a direct call, a runCode function and a search entry; a management op of the models/profiles is GraphQL only like the other packages' management ops); Tests/FoundationModelsACPAgentTests/RuleGateShortFormTests.swift:403; Tests/FoundationModelsACPAgentTests/SkillOutputProtectionTests.swift:263.
C: Tests/FoundationModelsACPAgentTests/ModelsConformanceTests.swift:53 (`GraphQLCatalogConformance.problems(...)` → the group check).
Prepare on a branch against Extras `step4`; MERGE only in the window. Tests: the models tool's model view and the GraphQL-only ops (a model call of a GraphQL-only models op gets the corrective). #tool-surface #break
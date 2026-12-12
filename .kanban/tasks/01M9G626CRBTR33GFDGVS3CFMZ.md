---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9g9agfvbxzqht31b0becvpj
  text: |-
    Rules main 1244aa5 (board 606d0e5) has the fix. The subject of a marked field carries the endpoint call AND each mark's (tool, op) call, so `commands: [code_index stop lsp]` / `tools: [code_index]` apply through `codeContext` and through `sah`. A field with no mark keeps its hints unseen and fails closed, and the judge decides. Rules test: RuleGateFieldToolTests. Small break: `RuleWork.mutation` has a new value, `operations: [ActionSubject.Call]? = []`. A pattern match in our code may need it; the compiler shows it.
    The pin lane takes Rules ≥ 1244aa5 (it must also contain fedfd2b, the stopWatching), and removes `withKnownIssue` from CatalogGroupCompositionTests.aRuleDeniesAMutationOfTheCodeGroup.
  timestamp: 2026-12-10T15:32:04.219230+00:00
- actor: claude-code
  id: 01m9gbdk8a0xx3bt2naa41zctt
  text: 'The app line (Rules 7eda8b9) is reachable through a READ: the git group''s content fields (GitCommit.diff, GitStatusFile.diff, GitBlameLine.text, GitEntityChange.before/afterContent) are marked `read file` of the tool `files`. So `commands: [files read file]` misses `graphql { git { commit { diff } } }`. Lane X pins the Rules backport `security-subject-fix` and adds the test with a real repository. The pin lane of the joined set adds the same git-read test with Rules >= 1244aa5.'
  timestamp: 2026-12-10T16:08:42.506969+00:00
- actor: wballard
  id: 01m9n23e0sryk497cxnqx80g1d
  text: A commands hint of an operation tool denies its GraphQL mutation (Rules 1244aa5, in the pin 206e7136); the test no longer has a known issue (070aeaec). Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:02:04.441934+00:00
position_column: done
position_ordinal: ffffffffce80
title: 'Rules: a commands hint of an operation tool does not match its GraphQL mutation'
---
Found by lane R (joined set watcher/one, 2026-12-10). `CatalogGroupCompositionTests.aRuleDeniesAMutationOfTheCodeGroup` is red: a project rule with the hint `commands: [code_index stop lsp]` does not deny `mutation { code { stopLanguageServers } }`; the mutation runs.

Cause (Rules c062496): `RuleGateFieldCheck.work(of:)` gives `RuleWork.mutation(endpoint:field:...)`, and the subject of a mutation has ONE call `(tool: endpoint, op: field)` and no lookup (`RuleWork.valuedSubject`). `CommandHint.matches` compares the first word of the hint with the tool of the call. The endpoint of the `code` group is `codeContext`, not `code_index`, so the rule is no candidate. For the other groups the endpoint name is the tool name (kanban, agents, skills ...), so they pass by chance. A rule written for the model tool operation is thus open through `graphql`.

API that Rules must give (shared code first, the host does not copy the match): the subject of a field work also has one call for each declared operation of the field (`GraphQLFieldWork.operations`: `(tool: operation.tool, op: operation.descriptor.opString)`), so a `commands` hint on the tool of the operation matches the mutation. Then remove the `withKnownIssue` in `aRuleDeniesAMutationOfTheCodeGroup` (FoundationModelsACPAgent) and pin the Rules commit.
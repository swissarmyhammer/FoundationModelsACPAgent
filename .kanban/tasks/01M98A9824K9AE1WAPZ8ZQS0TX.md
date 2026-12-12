---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m98abcnzzdn5swa9s5fg934x
  text: |-
    Changes of Extras to the shape, accepted by the coordinator (2026-12-07). They replace the description where they differ.
    1. The mark names the OPERATION of the field: `GraphQLFieldOperation { tool, op, renamedParameters }`, not a `work` flag. The host runs the hooks and the deny rules for EACH field whose mark names an operation, as a tool call of `add skill` gets hooks today. One declaration, with the check "each operation has a field".
    2. `fieldMarks` is a table beside the schema, not a builder modifier (Kanban writes SDL by hand). The conformance check requires each root field in the table, and each name of the table in the schema.
    3. An endpoint with `.none` keeps the rule of today (queries yes, mutations no) until its package moved. A read with no mark gives `EXTERNAL_CLIENT_NOT_ALLOWED`.
    4. ONE gate function in Extras. Our tunnel AND `GraphQLTool` (a document tool such as `run kanban`, which runs mutations for the model with no check today) both call it. `GraphQLRootFields.select` gives the canonical root fields with the variables applied and `input` opened into the parameters of the operation, with the same `NameRewrite` pass as the endpoint.
    5. All or nothing: each selected field is checked before the first one runs. A field under `@skip(if: true)` is still checked.
    Our part: the host function calls the gate of Extras, gives it the viewer, the session, the hooks and the seam of the rule check, which stays ours.
    - [ ] Check that `run kanban` and each other document tool of ours (`query settings` of `SettingsTool`) go through the gate too, and add a test for each.
  timestamp: 2026-12-07T13:16:06.207230+00:00
- actor: claude-code
  id: 01m9fv9rcj9gnkpjeavpe3vxqs
  text: 'TRIAGE 2026-12-10: DONE — the one gate is on origin/main: the tunnel calls Extras `GraphQLGate.check` before execute/subscribe (Agent/GraphQLTunnel.swift:123-148), the settings document tool calls it too (Settings/SettingsTool.swift:158, a041e3ab ^jf5nj5y), marked work fields go to the rule gate (6a86f4c6 ^bvb4ck3; b5b42ca2, b2d499de, 5638d214 ^z8700f2; marks of our endpoints in Agent/EndpointChangeMarks.swift, ^014r33j). The external-viewer half is replaced by the user decision of ^r8pyp20 (the external client concept goes), so `ModelsGraph.refuseExternal` is removed there, not here.'
  timestamp: 2026-12-10T11:26:59.474753+00:00
position_column: done
position_ordinal: ffffffffb780
title: 'One gate in the GraphQL tunnel: the mark of a field decides for external viewers and for work'
---
## Why
Decisions of the user (2026-12-07, through the coordinator): an external client gets no operation that is not marked safe, and a forgotten mark refuses. Work that the person starts in the app gets the same hooks and deny rules as work of the model ("Yes, the same checks"), with no permission question.

## Waits for
The mark in Extras (`GraphQLFieldMark`, `GraphQLFieldMarks`, `GraphQLRootFields.select`), and the fields marked in each package. After steps 2 and 3. The coordinator sends the ids.

## The accepted shape
- Extras: `GraphQLFieldMark { externalViewer: Bool; work: GraphQLFieldWork? }`, `GraphQLFieldWork { tool; op }`, collected by the toolkit when a field is added (`.externalViewer()`, `.runsWork(tool:op:)`), and `GraphQLEndpoint.fieldMarks` (default `.none`).
- Our host: ONE function in the tunnel, used by `executeGraphQL` and by the subscriptions (`GraphQLTunnelSubscription.swift`). No list of field names.
  1. Select the root fields with the name rules of the endpoint: a GraphQL alias checks the field name; a name alias or verb synonym is canonicalized; fragments are resolved; `@skip`/`@include` do not change the check. A document that does not parse, or a name that cannot be canonicalized, is refused.
  2. `external` viewer: each root field with no mark, or with `externalViewer == false`, gives `EXTERNAL_CLIENT_READ_ONLY`, for queries, mutations and subscriptions. `__typename`, `__schema` and `__type` are allowed (the schema is not a secret).
  3. `userDevice` viewer and a field with `work`: `PreToolUse` (a new tool call id, the tool name, `{"op": op, …arguments}`), a block gives `HOOK_BLOCKED` with the reason; the rule check gives `RULE_DENIED` with the rule ids in `extensions`; the run is under `HookSession.$current`; then `PostToolUse`. No question to the person. A hook that rewrites the arguments: refuse for now.
  4. A field with `work` and no session gives `WORK_NEEDS_SESSION`. The tunnel reads the `sessionId` of a call to an agent endpoint too (today it ignores it, `GraphQLTunnel.swift:120-122`), so the rules and hooks of that project apply.
- The rule check point does not exist yet (`AgentRules.swift:61` gives `checker: nil`; Rules and Multitool design it, cards MT-1 and MT-6). Until it exists, the host function calls an empty seam, and a test proves that the seam is called for each work field. The model path and this path must call the same function.

## Work
- [ ] Tests: an external viewer and a field with no mark (query, mutation, subscription); an alias and a fragment cannot hide a field; a `userDevice` work field calls `PreToolUse`, the seam and `PostToolUse`; a hook block; a work field with no session.
- [ ] Remove the hand check of `models` (`ModelsGraph.refuseExternal`) and of `settings` when they have marks.
- [ ] The full `swift test` is green. #security
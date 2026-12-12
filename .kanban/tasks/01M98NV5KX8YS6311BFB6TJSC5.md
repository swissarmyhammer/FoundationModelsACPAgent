---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fv9z348yf6nwe5npntgnw3
  text: 'TRIAGE 2026-12-10: STALE — the user decision of 2026-12-08 on ^r8pyp20 removes the "external client" concept: the checks `requireReadAccess()` (Settings/SettingsGraphSchema.swift) and `refuseExternal` (Models/ModelsGraph.swift:284) are deleted there (step A), not moved into field marks. Extras ^7z1abeh removes `GraphQLFieldMark.externalViewer` itself.'
  timestamp: 2026-12-10T11:27:06.340949+00:00
position_column: done
position_ordinal: ffffffffc480
title: The external refusals of `settings` and `models` become field marks of Extras
---
## Why
The review of ^89wnkyh (013a6da9..4cac916f) found that the test of the trust `external` is written twice: `SettingsGraphContext.requireReadAccess()` (`Settings/SettingsGraphSchema.swift:356`) and `ModelsGraphResolver.refuseExternal` (`Models/ModelsGraph.swift:279`). The mutation side uses `GraphQLViewer.requireMutationAccess(for:)` of Extras. Two copies can drift when a trust level is added.

`GraphQLViewer` is in Extras, so a shared helper cannot go beside `requireMutationAccess` from this package. Extras builds the field marks now (`GraphQLFieldMark { externalViewer, operation }`, `GraphQLEndpoint.fieldMarks`, `GraphQLGate.check`, accepted by the coordinator 2026-12-07). That table is the one home of the rule.

## What
When the Extras field marks are on `main` (the coordinator sends the id):
- `settings`: give each read field and each mutation its mark (`externalViewer: false`), and remove `requireReadAccess()` and the per-resolver checks. Keep the codes: `UNTRUSTED_CLIENT` for a read, `EXTERNAL_CLIENT_READ_ONLY` for a change (or the code that the gate gives; the coordinator decides if the codes change).
- `models`: the same for `refuseExternal`.
- The tunnel calls `GraphQLGate.check` before `execute` (part of the rule gate wiring).

## Acceptance
- No hand-written test of `trust != .external` stays in the `settings` and `models` resolvers.
- `SettingsExternalViewerTests` and the tunnel test of the `changes` subscription stay green with no change to their codes (or with the decided codes). #security
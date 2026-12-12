---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9e6bg92nqswfxp4f1n63t3h
  text: 'UNBLOCKED: CodeContext main 899d8c2 (code 98d4095; green on Extras cf85f4b) renames THREE types of the `code` group: Diagnostic→CodeDiagnostic, DiagnosticSeverity→CodeDiagnosticSeverity (agreed with Agents), File→CodeFile (it clashed with Multitool''s `files`). CodeContext checked its 32 type names against every group we compose: only DateTime and JSON are shared, and identical. The mount patch is in the scratchpad (m5pr2v5-mk1ja7g-with-zrrkt8x.patch). Mount the `code` group in the joined watcher+strict branch (CodeContext ≥ 899d8c2) with `theGroupsOfASessionComposeOneSchema` covering it. (CodeContext''s test target needs `refusesUnknownCaller:` on Extras 2dc506a: its card ^tw8zb5y, test-only.)'
  timestamp: 2026-12-09T20:01:42.178623+00:00
- actor: claude-code
  id: 01m9fv7mndez1bbk6e2gwfegds
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — 95da9e87 "feat(code): the code group of CodeContext in the one sah endpoint (^mk1ja7g)" is on origin/watcher/one 132d0e1a only; it is not an ancestor of origin/main b1f2493c.'
  timestamp: 2026-12-10T11:25:50.125102+00:00
- actor: wballard
  id: 01m9n27g5ahqvqnkrggw1ern7a
  text: The code group of CodeContext is in the one sah composition. Commit 95da9e87; tests CatalogGroupCompositionTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:04:17.706101+00:00
position_column: done
position_ordinal: fffffffff780
title: The code group of CodeContext joins the session's sah composition
---
Coordinator (2026-12-09): CodeContext main 0579a54 makes its `code` group public as `CodeContextGraph.catalogGroup`. We build our own CodeContextGraph today: map the sessions with `GraphQLCatalogGroup.with(endpoint:)` and mount it in the composition like the other groups (marks at 6c9927f: start lsp [change, network], stop [change], rebuild [change, delete]). Tests: `graphql` lists `code`; a project rule can deny a code mutation; the composition still makes one schema; the counting test (stop 0, rebuild 0, start 1). After lane z45pcx5. #tool-surface
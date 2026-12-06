---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m969218m8adbjv1mk39gvdww
  text: |-
    ### implement — changed
    - evidence: commit 9601410e on the branch worktree-agent-a4ba749310e5f9ca7 (base 371be25c). 3 files: ModelsGraph.swift, ModelsGraphError.swift, ModelsGraphProfileFileTests.swift. RED: 2 tests failed on the old message. GREEN: 103 tests in 5 suites pass (filter `ModelsGraph|GraphQLTunnel|ToolCatalog`). No warning from Sources or Tests.
    - note: `refuseExternal` stays as the one guard of the mutations; it throws the shared error. The message on the wire is now the message of Extras; the code is the same.
    - open subtask: the full `swift test` did not run in the worktree, as the coordinator ordered. Run it in the main tree after the merge.
    - next: merge, full test, review.
  timestamp: 2026-12-06T18:15:02.164123+00:00
- actor: claude-code
  id: 01m969d8vpcr2rep30qwe2cekj
  text: |-
    ### review — clean
    - evidence: `review sha 7fb46a22~1..7fb46a22`: 0 findings, 3 files reviewed, 7 validator runs attempted, 0 failed. There are no earlier findings.
    - note: the last subtask is ticked on the report of the caller: the full `swift test --skip-build` at 49de9301 was green (3215 tests in 347 suites, 0 failures). The implement record reports no warning from Sources or Tests. The review did not build or test.
    - next: none. The task moves to done.
  timestamp: 2026-12-06T18:21:10.390716+00:00
- actor: claude-code
  id: 01m969xdhp8ypzh5cwde22sc6j
  text: |-
    ### finish iteration 1 — clean
    - implement: changed — the shared `GraphQLToolkitError.externalClientReadOnly` of Extras
    - test: green — full swift test at 49de9301, 3215 tests, 0 failures
    - commit: 7fb46a22 (local, not pushed yet)
    - review: clean — 0 findings; task in done
  timestamp: 2026-12-06T18:29:59.478849+00:00
position_column: done
position_ordinal: ffffffe980
title: The profile mutations use GraphQLToolkitError.externalClientReadOnly of Extras (rest of ^0ddkfw9)
---
## Why
^0ddkfw9 (8ad0a787) added its own `ModelsGraphError.externalClientReadOnly`, because the Extras main of that time (615882f) had no shared case. Extras main now has `GraphQLToolkitError.externalClientReadOnly` (`Sources/FoundationModelsExtras/GraphQL/CodedError.swift:73`, code `EXTERNAL_CLIENT_READ_ONLY`). The TestudoApp coordinator (swissarmyhammer-92, 2026-12-06) asks to use the shared case. The contract is `../TestudoApp/features/catalog-contract.md`.

## Change
- [x] `saveProfile` and `deleteProfile` throw `GraphQLToolkitError.externalClientReadOnly` for a viewer with the trust `external`.
- [x] Remove `ModelsGraphError.externalClientReadOnly` and the private `refuseExternal` copy if the shared case covers it.
- [x] The wire code stays `EXTERNAL_CLIENT_READ_ONLY`. The tests of ^0ddkfw9 still pass.
- [x] `swift build --build-tests` has zero warnings. The full `swift test` is green. #tool-consistency
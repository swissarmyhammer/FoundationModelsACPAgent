---
assignees:
- claude-code
position_column: doing
position_ordinal: '8980'
title: The profile mutations use GraphQLToolkitError.externalClientReadOnly of Extras (rest of ^0ddkfw9)
---
## Why
^0ddkfw9 (8ad0a787) added its own `ModelsGraphError.externalClientReadOnly`, because the Extras main of that time (615882f) had no shared case. Extras main now has `GraphQLToolkitError.externalClientReadOnly` (`Sources/FoundationModelsExtras/GraphQL/CodedError.swift:73`, code `EXTERNAL_CLIENT_READ_ONLY`). The TestudoApp coordinator (swissarmyhammer-92, 2026-12-06) asks to use the shared case. The contract is `../TestudoApp/features/catalog-contract.md`.

## Change
- [ ] `saveProfile` and `deleteProfile` throw `GraphQLToolkitError.externalClientReadOnly` for a viewer with the trust `external`.
- [ ] Remove `ModelsGraphError.externalClientReadOnly` and the private `refuseExternal` copy if the shared case covers it.
- [ ] The wire code stays `EXTERNAL_CLIENT_READ_ONLY`. The tests of ^0ddkfw9 still pass.
- [ ] `swift build --build-tests` has zero warnings. The full `swift test` is green. #tool-consistency
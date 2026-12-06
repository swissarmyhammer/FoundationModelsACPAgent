---
comments:
- actor: claude-code
  id: 01m96c01ks70vqgq810tm4jw6h
  text: |-
    Research: the id is known here today. `MarketplaceStore.marketplaceLayers()` of FoundationModelsExtras gives each layer with `provenance.id`. That id is `MarketplaceIdentity.preFetchKey`: the alias of the source, or else the repository name. `MarketplaceEntry.id` of `MarketplaceRegistry` has the same value, and the marketplace type of the `skills` endpoint gives it as `id`. `ProfileMarketplaces.folders(of:)` drops it: it keeps only `profilesDirectory`. Thus ^zq7zaf4 is not necessary.

    Siblings (origin/main): Agents, Skills and Rules have no `marketplaceId` field yet. Their older `marketplace` fields come from the same `MarketplaceProvenance`.
  timestamp: 2026-12-06T19:06:22.713031+00:00
- actor: claude-code
  id: 01m96gxdscpsce4kcw7zg223dm
  text: |-
    ### implement — changed
    - evidence: 13 files, not committed. Sources: ProfileMarketplaces.swift, ProfileStore.swift, ModelsEngine.swift, ModelsGraph.swift, ModelsGraphTypes.swift, ModelsToolAnswers.swift. Tests: ProfileMarketplaceFixture.swift, ModelsGraphProfileCatalogTests.swift, ModelsToolTests.swift, ProfileStoreTests.swift, Fixtures/models.graphql. Docs: README.md, ARCHITECTURE.md.
    - tests: 3 of the 4 new tests failed before the change. `anOverrideHasNoMarketplaceId` passed from the start, because it protects the null value. After the change, the filter `ModelsGraph|ModelsTool|ProfileStore|ProfileFile|ProfileMarketplace` gives 202 tests in 15 suites, all passed. The full suite did not run.
    - build: "Build complete!", no warning from Sources/ or Tests/. `swift format lint -s` gives no finding on an added line.
    - the id: `MarketplaceLayer.provenance.id` of Extras, the same value as `MarketplaceEntry.id`. The schema difference is one added nullable field, `marketplaceId: ID`; the version stays "2". In the tool, a field with no value is absent, as for each other null field.
    - open: a project `config.yaml` can have its own marketplace list. The id of such a marketplace is not in the list of the server. This card changes nothing for that; the coordinator has the point.
    - next: commit, then review.
  timestamp: 2026-12-06T20:32:19.756520+00:00
- actor: claude-code
  id: 01m96hrdv3m879ygjaecpqb61t
  text: |-
    ### review — clean
    - evidence: `review sha 5e9ba94b~1..5e9ba94b` gave 0 findings (0 confirmed, 0 refuted). 7 parts attempted, 0 failed, 0 skipped. 10 files reviewed. 9 files not reviewed: 6 board files (`.reviewignore`), and `ARCHITECTURE.md`, `README.md` and `Tests/Fixtures/models.graphql` (no validator matches them).
    - The card had no earlier findings.
    - next: none. The card is in `done`.
  timestamp: 2026-12-06T20:47:04.547188+00:00
- actor: claude-code
  id: 01m96hrq068yyth055st86yghj
  text: |-
    ### finish iteration 1 — clean
    - implement: changed — 13 files, `marketplaceId` in the endpoint and in the tool
    - test: green — full swift test, 3264 tests in 350 suites, 0 failures
    - commit: 5e9ba94b (local, not pushed)
    - review: clean — 0 findings; task in done
    - The point about the marketplace list of a project goes to the coordinator in the final message of the group. It is not sent yet.
  timestamp: 2026-12-06T20:47:13.926324+00:00
position_column: done
position_ordinal: ffffffed80
title: '`marketplaceId` on a profile'
---
A profile that comes from a marketplace has the field `marketplaceId`, the id of that marketplace; it is null for a local profile. The contract gives this field to each item, and no task of this board added it to a profile.

- [x] `Profile.marketplaceId` in the `models` endpoint.
- [x] `show profile` and `list profiles` of the tool give the same field.
- [x] Tests, docs and the schema fixture.

## Context

This task is a part of the catalog contract work (TestudoApp `features/catalog-contract.md`, section "The item"; D249, D251). Do it after ^007cmva. It needs the profile layer of FoundationModelsMarketplaces only when the id is not known here today.

#tool-consistency
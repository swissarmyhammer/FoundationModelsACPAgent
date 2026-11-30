---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8qb2n3r4j8992vc1j7x831q
  text: |-
    Research:
    - Pins: Package.swift tracks each family sibling on branch `main`; Package.resolved holds the revision. Old pins: Extras dfc22d87, Skills f9ce3ec5, Router 16988ff7, Multitool 09e462c2. The tips of origin/main are now the target commits (Extras 9f6e536, Skills 1e4c5c7, Router 3d4d6b04, Multitool 65732d30).
    - Extras 9f6e536: `MarketplaceLayer.marketplaceRoot`, `profilesDirectory`, `marketplaceDocument`. A snapshot now copies `profiles/` and `MARKETPLACE.md`. Before 9f6e536 a git snapshot had no `profiles/` folder, thus the D226 git path gave no profile.
    - D226 code: `ProfileMarketplaces.root(of:)` makes the root from the `file://` URL. With a `path`, that is wrong: Extras gives `<folder>/<path>`.
    - Skills 1e4c5c7: GraphQL `Marketplace.description` comes from `registry.marketplaceDescription(id:)`, through `MarketplaceLayer.marketplaceDocument`. The session `skills` endpoint is `SkillsCatalogTool.graphQLEndpoints` (name `skills`).
    - The fixture `Resources/ProfileMarketplace` is a `file://` source with no `path`: layer root `<folder>/skills` (absent), marketplace root `<folder>`. It already fits the layout of Extras. Plan: add `MARKETPLACE.md` to it, for the description test.
    - mlx-swift-lm pin 86dfc598 is older than 1f39944; Cluster pin 7ef31bd is older than Cluster main 67dd911.
  timestamp: 2026-11-30T23:01:43.160725+00:00
- actor: claude-code
  id: 01m8qbdm7y07dq05xs39vj4djz
  text: |-
    Implementation:
    - `ProfileMarketplaces.folders(of:)` now maps each layer to `MarketplaceLayer.profilesDirectory`. The `root(of:)` path and the `file://` scheme code are removed. `ProfileFile.folderName` is now `MarketplaceLayer.profilesDirectoryName`.
    - The fixture `Resources/ProfileMarketplace` keeps its layout (it already is the Extras layout for a `file://` source with no `path`) and gets a `MARKETPLACE.md`. `ProfileMarketplaceFixture.marketplaceDescription` holds its description.
    - New tests: `ProfileMarketplacesTests` (no path with a `skills` folder; a `path`; a cloned git snapshot gives its `profiles`), `ComposedSessionEndpointsTests.theSkillsEndpointGivesTheDescriptionOfAMarketplace` (the fixture, `file://` with no `path`). RED before: the `path` test, the git test and the endpoint test failed; the no-path test passed (regression guard for the removed code).
    - Pins: Package.resolved is in .gitignore, thus the pin move is local only. `swift package update FoundationModelsExtras FoundationModelsSkills FoundationModelsRouter FoundationModelsMultitool` gives Extras 9f6e536, Skills 1e4c5c7, Router 3d4d6b0, Multitool 65732d3. Cluster stays at 7ef31bd and mlx-swift-lm at 86dfc59; the build compiles, so no `swift package update mlx-swift-lm` was necessary. No tracked file names a pin.
    - Docs: ARCHITECTURE.md and README.md tell where the profiles and MARKETPLACE.md of a marketplace are.
    - Full run: `swift test --skip-build` after "Build complete!": 3042 tests in 324 suites passed, 1 known issue (the `withKnownIssue` of HarnessSmokeTests, already there).
  timestamp: 2026-11-30T23:07:42.718105+00:00
- actor: claude-code
  id: 01m8qbdqc3t8p6f84z0fs67f3w
  text: |-
    ### implement — changed
    - evidence: 8 files — Sources/FoundationModelsACPAgent/Configuration/ProfileMarketplaces.swift, Sources/FoundationModelsACPAgent/Configuration/ProfileFile.swift, Tests/FoundationModelsACPAgentTestSupport/ProfileMarketplaceFixture.swift, Tests/FoundationModelsACPAgentTestSupport/Resources/ProfileMarketplace/MARKETPLACE.md (new), Tests/FoundationModelsACPAgentTests/ProfileMarketplacesTests.swift, Tests/FoundationModelsACPAgentTests/ComposedSessionEndpointsTests.swift, ARCHITECTURE.md, README.md; Package.resolved (gitignored) moved. swift test: 3042 tests passed, 0 failures.
    - next: /review
  timestamp: 2026-11-30T23:07:45.923625+00:00
- actor: claude-code
  id: 01m8qbjvpj20ma8agq131nvwcg
  text: |-
    ### test — green
    - evidence: swift build --build-tests — "Build complete!", 0 package warnings (only the dependency note "missing creator for mutated node ... mlx-swift_Cmlx.bundle"); swift test --skip-build — 3042 tests in 324 suites passed, 0 failed, 0 skipped. One known issue: the test orderedSubsequenceAssertionChecksOrderWithGaps uses withKnownIssue on purpose to prove the assertion helper fails on a reversed pair. The test is old and not in this change.
    - next: review. No code changed by this test step. Nothing committed.
  timestamp: 2026-11-30T23:10:34.194869+00:00
position_column: doing
position_ordinal: '80'
title: Read profiles from MarketplaceLayer.profilesDirectory; move pins to Extras 9f6e536, Skills 1e4c5c7, Router 3d4d6b0, Multitool 65732d3
---
Request from the TestudoApp coordinator (session testudoapp-4f), after D226.

## 1. Profiles directory (FoundationModelsExtras 9f6e536)
A marketplace snapshot now has `profiles/` and `MARKETPLACE.md`. Correction from Extras: a `file://` source with no `path` has the layer root `<folder>/skills`, not `<folder>`. Thus `<layer root>/profiles` is wrong for that source.
- [x] Read the marketplace profiles from the new API `MarketplaceLayer.profilesDirectory` for each kind of source (git and `file://`). Remove the `<layer root>/profiles` path in the D226 code (eea8b45, 508dd3e; see `Configuration/ProfileMarketplaces.swift`).
- [x] Add a test with a `file://` fixture marketplace that has no `path`. Make sure that the current fixture still works, or move it to the layout that Extras expects.

## 2. Pins
- [x] Move the pins to Extras 9f6e536, Skills 1e4c5c7, Router 3d4d6b0 and Multitool 65732d3.
- [x] Skills 1e4c5c7 adds `description: String!` to the GraphQL `Marketplace`, and `SkillsRegistry.marketplaceDocument(id:)`. Make sure that the `skills` endpoint of this agent gives `description`. Add a test.

## 3. Note
FoundationModelsCluster main needs mlx-swift-lm stable 1f39944 or newer (RemoteModelOp). If a stale checkout does not compile, run `swift package update mlx-swift-lm`.

## After the push
Send the commit hash to the TestudoApp coordinator. Testudo then moves all its pins and runs the real-profile check.

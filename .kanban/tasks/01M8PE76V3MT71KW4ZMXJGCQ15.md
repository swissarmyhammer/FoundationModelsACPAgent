---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m8pek2v0x7v41kjw1csrzwsn
  text: |-
    Research (picked up 2026-11-30).

    Facts:
    - `requires` value: skills commit f172499 adds `requires: "0.1.0"` (quoted string) at the end of each profile. The agent version is `RoutedACPAgent.buildVersion` ("0.1.0", Agent/Initialization.swift).
    - GAP in a dependency: the Extras `SnapshotWriter` copies only the skills, `agents/` and the partials into `<cache>/<id>/current`. It does not copy the root `profiles/` folder. Evidence: `~/.cache/skills/marketplaces/skills-d4fdad4e/current -> snapshots/f342e0e` has no `profiles/`. A `file://` folder marketplace (no `.git`) is read directly, thus its `profiles/` is visible. Brief for Extras: /Users/wballard/github/swissarmyhammer/.briefs/profiles-in-marketplace/extras.md. Coordinator told (SendMessage). Until Extras copies `profiles/`, the github marketplace gives no profile.
    - The agent has no agent-level marketplace store: each session starts its own `MarketplaceStore` (ToolCatalog.startSkillsMarketplaces). `MarketplaceStore.init` reads the cache from disk with no fetch, thus `marketplaceLayers()` gives the roots with no network. `start()` fetches.
    - `ResolutionProgress` (Router) has internal setters and no marketplace phase. No progress path for marketplace events exists in the agent.

    Design:
    - `DefaultProfiles` replaces `BundledProfiles`: only the names (large, medium, small), the order, the target memory table and the D203 choice. No profile file, no `Bundle.module` read.
    - `ProfileLayer.marketplace` replaces `.bundled` (GraphQL `MARKETPLACE`).
    - `ProfileMarketplaces`: the merged `tools.skills.marketplaces` list of a cwd, the `<layer root>/profiles` folders (read from the cache, highest precedence first), and the first clone (start a store when a git source has no snapshot, wait, give each `MarketplaceEvent` to a progress callback and to the log).
    - `ProfileFile` accepts `requires:` (a semantic version string). `AgentVersion` parses and compares. `ProfileLayers.list` leaves out a file whose `requires` is higher than the agent; `ProfileLayers.unsupported(cwd:)` lists them; the models graph gives them as `Query.profileNotes`.
    - A load where no layer has the profile name and no layer has the fallback name: a warning, and the profile is not resolved; the agent start fails with a clear `ProfileResolutionError`. A configuration made in code keeps Router's `ProfileDefinition` defaults (Router's own defaults, not a profile file of this package).
    - Tests: fixture marketplace `Tests/FoundationModelsACPAgentTestSupport/Resources/ProfileMarketplace/profiles/*.yaml` (same text as skills f172499), given as a `file://` marketplace by the defaults layer of the test fixtures.
  timestamp: 2026-11-30T14:43:52.800689+00:00
- actor: claude-code
  id: 01m8pgyxz0za2fsx8fz1t88c06
  text: |-
    Implementation landed (not committed).

    What changed:
    - Removed `Resources/profiles/{small,medium,large}.yaml` and the resource of `Package.swift`. `BundledProfiles` is now `DefaultProfiles`: names, order, target memory, and the D203 choice `fallbackName(using:from:)`. No `Bundle.module` profile read.
    - New `AgentVersion` (semantic version compare; `current` = `RoutedACPAgent.buildVersion`). `ProfileFile` accepts `requires:` (quoted string or whole number; `0.1` unquoted is an error that names the file).
    - New `ProfileMarketplaces`: merged list of a cwd (`ConfigurationLoader.marketplaceSources()`), the `profiles` folder of each marketplace (git: `<snapshot>/profiles`; local `file://` folder: `<folder>/profiles`, because the local layer root is its `skills` folder), `cloneMissing` (update of each git source with no snapshot; steps `.cloning(ids:)` and `.finished(event)` to a callback and to the log), `firstModelChoice` (clone then choice) and `fallbackName` (no clone). `makeStore` is shared with `ToolCatalog`.
    - `ProfileLayers`: project, user, marketplace; leaves out a file whose `requires` > agent (a lower layer applies); `unsupported(cwd:)`. `ProfileLayer.marketplace` / GraphQL `MARKETPLACE`. Models graph `Query.profileNotes(cwd:)` (`ProfileNote`: name, layer, path, requires, agentVersion, text).
    - Loader: a load with no profile and no fallback profile gives `ConfigurationWarning.noProfile`, sets `ProfileConfiguration.isUnavailable`; `resolveResident` then throws `ProfileResolutionError` (no compiled fallback). Doctor fix text added. In-code `ProfileConfiguration().definition` is Router's `ProfileDefinition(name:)` defaults.
    - `RoutedACPAgent.init` and `ComposedAgent.compose` call `firstModelChoice` and take `marketplaceProgress:`; the CLI `compose` writes each step to stderr. `config show`/`doctor` use `fallbackName` and make no clone.
    - D203 choice reads the effective profile of each default name (first layer wins); with no default profile or no fit it is `small`.
    - Tests: fixture `Tests/FoundationModelsACPAgentTestSupport/Resources/ProfileMarketplace/profiles/*.yaml` = skills f172499 files byte for byte. `ProfileMarketplaceFixture` (file:// source, toolsYAML, defaults env, copyProfiles). Stub agents and integration defaults layers name the fixture marketplace. Config/settings fixtures of other sections copy the fixture files into the user layer (else every codec test sees `noProfile`).

    What did not work / notes:
    - First tried a defaults layer with the fixture marketplace in `ConfigurationLoaderTests.Fixture` and `SettingsFoldersFixture`: about 25 codec tests broke (tools.skills list and sources differ). Switched those fixtures to user-layer copies; profile suites keep the marketplace path.
    - `IntegrationTests/Package.resolved` (untracked) was stale: it pinned mlx-swift at ml-explore with a fork-only commit. Ran `swift package --package-path IntegrationTests update` (backup in the session scratchpad). After that the IntegrationTests package builds.
    - Extras gap stays open (see description).
  timestamp: 2026-11-30T15:25:18.176763+00:00
- actor: claude-code
  id: 01m8pgz5bw6paqt9jrwgvmmveh
  text: |-
    ### implement — changed
    - evidence: `swift build --build-tests` Build complete; `swift test --skip-build` 3034 tests in 323 suites passed, 0 failures (1 known issue, the existing `withKnownIssue` in HarnessSmokeTests); `swift build --package-path IntegrationTests --build-tests` Build complete. 72 files touched (git status), new: Configuration/AgentVersion.swift, Configuration/ProfileMarketplaces.swift, TestSupport/ProfileMarketplaceFixture.swift, TestSupport/Resources/ProfileMarketplace/profiles/{large,medium,small}.yaml, AgentVersionTests.swift, ProfileMarketplacesTests.swift; removed Resources/profiles/*.yaml; BundledProfiles.swift renamed to DefaultProfiles.swift.
    - open: Extras snapshot does not copy `profiles/` (brief extras.md); the github marketplace gives no profile until it does.
    - next: /review
  timestamp: 2026-11-30T15:25:25.756287+00:00
- actor: claude-code
  id: 01m8ph43spac7qw03gvctghrdn
  text: |-
    ### test — green
    - evidence: swift build --build-tests, Build complete!; swift test --skip-build, 3034 tests in 323 suites passed, 0 failed, 0 skipped. One known issue is the planned withKnownIssue in HarnessSmokeTests (it proves the order check fires). A rebuild of all changed Swift files gave 0 compiler warnings. The only build message is the llbuild note "missing creator for mutated node" for the mlx-swift_Cmlx.bundle of the mlx-swift dependency. It is not from this repository.
    - next: review
  timestamp: 2026-11-30T15:28:07.990478+00:00
- actor: claude-code
  id: 01m8ph4wsmymbbv468a47rtek6
  text: |-
    ### commit — changed
    - evidence: 6262940 feat(profiles): read the model profiles from the marketplace layer (Testudo D226)
    - next: review
  timestamp: 2026-11-30T15:28:33.588990+00:00
position_column: doing
position_ordinal: '80'
title: Read the model profiles from the marketplace, with no compiled profile (Testudo D226)
---
User order (Testudo D226): "our default profiles should be in our skills marketplace, not compiled into acp agent".

Brief: /Users/wballard/github/swissarmyhammer/.briefs/profiles-in-marketplace/acpagent.md

## Now
- `Sources/FoundationModelsACPAgent/Resources/profiles/{small,medium,large}.yaml` are compiled in.
- `Configuration/BundledProfiles.swift` reads them with `Bundle.module`.
- `Configuration/ProfileFile.swift:61` says the resources of the library are one layer.

## Do
- [x] Remove the three YAML files and the resource layer (`BundledProfiles`).
- [x] The layers are project (`<cwd>/.<name>/profiles/`), user (`Agents/profiles/`) and marketplace (`profiles/` of each cached marketplace, read-only), in that order.
- [x] A marketplace profile has `requires:` (the lowest agent version). A profile with a `requires` higher than this agent is not listed. The models graph gives a note with its name. Agree the value with the skills-73 session.
- [x] The first model choice waits for the first clone and shows its progress.
- [x] The D203 (d) fallback (no fit gives `small`) uses the `small` profile of the marketplace layer.
- [x] Tests use a `file://` fixture marketplace with the three profiles. No compiled profile stays.
- [x] Update the tests, the README and the docs.

## Dependency gap (Extras)
The Extras snapshot writer does not copy the root `profiles/` folder of a git marketplace into `<cache>/<id>/current`. Until Extras copies it, the github marketplace gives no profile. Brief: /Users/wballard/github/swissarmyhammer/.briefs/profiles-in-marketplace/extras.md.

## After the push
Send the commit hash to the TestudoApp coordinator (session testudoapp-4f).
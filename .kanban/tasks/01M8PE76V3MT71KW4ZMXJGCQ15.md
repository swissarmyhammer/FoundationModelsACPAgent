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
- actor: claude-code
  id: 01m8phpq86ybwx12jxrxtes4df
  text: |-
    ### review — findings
    - evidence: `review sha HEAD~1..HEAD` on eea8b45 (the amended commit; 6262940 is the old sha). 2 findings, 2 confirmed, 5 refuted, 49 attempted, 0 failed. Sources/acp-agent/AgentComposition.swift:345 (swift/error-handling), Tests/FoundationModelsACPAgentTests/ModelsGraphProfileFileTests.swift:89 (reuse/reuse). The two tests in the second finding are new in this commit, thus no written rule drops it.
    - next: correct the two open items in the `## Review Findings (2026-11-30 09:28)` section, then review again.
  timestamp: 2026-11-30T15:38:17.734052+00:00
- actor: claude-code
  id: 01m8phq8cwz072shfjwtcm8bz4
  text: |-
    ### finish iteration 1 — findings
    - implement: changed — 72 files
    - test: green — swift test --skip-build, 3034 passed, 0 failed
    - commit: eea8b45 (local; amended from 6262940)
    - review: findings — Sources/acp-agent/AgentComposition.swift:345, Tests/FoundationModelsACPAgentTests/ModelsGraphProfileFileTests.swift:89
  timestamp: 2026-11-30T15:38:35.292816+00:00
- actor: claude-code
  id: 01m8pj0qx3mjtwsv7msce6h7ta
  text: |-
    Review findings corrected (2026-11-30).

    1. `AgentComposition.fallbackProfileName` is now `async throws`. The `try?` is gone: the function lets the `DotfolderNameError` of `makeConfigurationLoader` go to the caller. It was the only `try?` in the file. Callers:
       - `ConfigCommand` `report`: `try await` (its `Throws:` doc already names `DotfolderNameError`).
       - `DoctorCommand`: new `Doctor.agentComponents(workingDirectory:environment:fitSource:)`. It catches the error and gives `LoaderFailureDoctor(error:)`, the same component that `components(...)` gives for a loader that cannot be made. Thus `doctor` names the reason and exits 1. `run()` calls it.
       - `ConfigInitTests.loader`: `try await`.
       - New test `DoctorRegistryTests.theAgentComponentsAreTheRegisteredComponents` (RED: build failed, no member `agentComponents`; GREEN after the function).
       Note: the throw path is not reachable in a test, because `dotfolderName` is a compiled-in constant.
    2. `ModelsGraphProfileFileTests`: new helper `futureProfileFixture(label:)` (fixture plus the `future` profile file, with the `requires` text in `futureRequires`), called from both "higher agent" tests. The same cause in the file: three tests (`aUserProfileHasNoTargetMemory`, `aDeleteRemovesTheUserProfile`, `aChildRunCannotDeleteAProfile`) repeated "make fixture, then save `custom`". New helper `savedProfileFixture(label:)` does that step one time, with `#require` on an empty error list.
  timestamp: 2026-11-30T15:43:46.083488+00:00
- actor: claude-code
  id: 01m8pj0ttx4q9tc5bryz6khzk5
  text: |-
    ### implement — changed
    - evidence: `swift build --build-tests` Build complete! (0 errors, 0 warnings); `swift test --skip-build` 3035 tests in 323 suites passed, 0 failed (1 known issue: the planned `withKnownIssue` in HarnessSmokeTests). 6 files: Sources/acp-agent/AgentComposition.swift, Sources/acp-agent/ConfigCommand.swift, Sources/acp-agent/DoctorCommand.swift, Tests/FoundationModelsACPAgentTests/ConfigInitTests.swift, Tests/FoundationModelsACPAgentTests/Doctor/DoctorRegistryTests.swift, Tests/FoundationModelsACPAgentTests/ModelsGraphProfileFileTests.swift. Both findings checked.
    - next: /review
  timestamp: 2026-11-30T15:43:49.085020+00:00
- actor: claude-code
  id: 01m8pj4gnd28jvfbvqp09m6qrr
  text: |-
    ### test — green
    - evidence: `swift build --build-tests` printed "Build complete!"; `swift test --skip-build` ran 3035 tests in 323 suites, 0 failed, 0 skipped. 1 known issue: the test orderedSubsequenceAssertionChecksOrderWithGaps uses withKnownIssue on purpose to test the harness. The build printed no compiler warning. It printed one build-system line from the mlx-swift dependency: "missing creator for mutated node ... mlx-swift_Cmlx.bundle/Contents/MacOS". No source file of this package causes it.
    - next: review, then commit.
  timestamp: 2026-11-30T15:45:49.741787+00:00
- actor: claude-code
  id: 01m8pj6vw85zxpdj30cs36qcwe
  text: |-
    ### review — clean
    - evidence: review sha HEAD~1..HEAD (508dd3e) — 0 findings, 0 confirmed, 0 refuted; 7 attempted, 0 failed; 6 files reviewed. The 2 prior findings (AgentComposition.swift:345, ModelsGraphProfileFileTests.swift:89) are checked.
    - next: Push the commit, then send the hash to the TestudoApp coordinator (session testudoapp-4f).
  timestamp: 2026-11-30T15:47:06.760210+00:00
position_column: done
position_ordinal: ffffffcb80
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

## Review Findings (2026-11-30 09:28)

> Scope: `review sha HEAD~1..HEAD` — reviewed the diffs only — lines this change added or modified. 65 file(s) reviewed, 12 not reviewed.

> 2 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 2 file(s)

> 10 file(s) not reviewed — no validator matched:
> - `ARCHITECTURE.md` — no validator matches this file
> - `README.md` — no validator matches this file
> - `Sources/FoundationModelsACPAgent/Resources/builtin.config.yaml` — no validator matches this file
> - `Sources/FoundationModelsACPAgent/Resources/profiles/large.yaml` — no validator matches this file
> - `Sources/FoundationModelsACPAgent/Resources/profiles/medium.yaml` — no validator matches this file
> - `Sources/FoundationModelsACPAgent/Resources/profiles/small.yaml` — no validator matches this file
> - `Tests/FoundationModelsACPAgentTestSupport/Resources/ProfileMarketplace/profiles/large.yaml` — no validator matches this file
> - `Tests/FoundationModelsACPAgentTestSupport/Resources/ProfileMarketplace/profiles/medium.yaml` — no validator matches this file
> - `Tests/FoundationModelsACPAgentTestSupport/Resources/ProfileMarketplace/profiles/small.yaml` — no validator matches this file
> - `cli-plan.md` — no validator matches this file

> ⚠️ tool rule 'code-hygiene/disallowed-constructs-swift' declined an item — it judged the rest of the code, and this it could not judge:
> disallowed-constructs-swift found no file at Sources/FoundationModelsACPAgent/Configuration/BundledProfiles.swift, so its constructs are unread

> ⚠️ tool rule 'code-hygiene/function-length-swift' declined an item — it judged the rest of the code, and this it could not judge:
> function-length-swift found no file at Sources/FoundationModelsACPAgent/Configuration/BundledProfiles.swift, so its bodies are unread

> ⚠️ tool rule 'code-hygiene/idioms-swift' declined an item — it judged the rest of the code, and this it could not judge:
> idioms-swift found no file at Sources/FoundationModelsACPAgent/Configuration/BundledProfiles.swift, so its declarations are unread

> ⚠️ tool rule 'code-hygiene/magic-numbers-swift' declined an item — it judged the rest of the code, and this it could not judge:
> magic-numbers-swift found no file at Sources/FoundationModelsACPAgent/Configuration/BundledProfiles.swift, so its literals are unread

> ⚠️ tool rule 'code-hygiene/missing-docs-swift' declined an item — it judged the rest of the code, and this it could not judge:
> missing-docs-swift found no file at Sources/FoundationModelsACPAgent/Configuration/BundledProfiles.swift, so its declarations are unread

- [x] `Sources/acp-agent/AgentComposition.swift:345` `swift/error-handling` — fallbackProfileName discards the reason a configuration load failed. The `try?` turns any load error into the default name `small`, and the caller cannot tell a failed load from a valid choice. Its doc says that is the intent, but no log or signal records the failure. Make the function `throws` so the caller learns why the load failed, or keep the fallback and log the caught error with the reason before returning `DefaultProfiles.smallestName`. If the silent fallback is intended, state that reason in the doc comment.
- [x] `Tests/FoundationModelsACPAgentTests/ModelsGraphProfileFileTests.swift:89` `reuse/reuse` — The marked lines in aProfileThatNeedsAHigherAgentIsNotARow repeat the setup of aProfileThatNeedsAHigherAgentGivesANote: the same fixture label pattern, the same writeProfileFile(named: "future", contents: "requires: \"99.0.0\"\n", in: fixture.userRoot) call, and the same agent-version-too-high profile. Two copies of one fixture step drift apart when the requires value or the profile shape changes. A shared helper, or one test that asserts both the note and the absent row, would keep one definition. Extract a static helper that creates the fixture and writes the future profile file, and call it from both tests. Alternatively, merge the two assertions into one test, since they check the same loaded state.

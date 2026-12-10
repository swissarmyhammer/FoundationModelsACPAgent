import Foundation
import FoundationModels
import FoundationModelsACPAgent
import FoundationModelsACPAgentTestJudge
import protocol FoundationModelsDecision.DecisionModel
import FoundationModelsExtras
import FoundationModelsRouter
import FoundationModelsRules
import Marketplace

/// The download URL of OpenTestudo that the stub host gives in the cases of
/// the `sandboxed` mode. The suites that test the OpenTestudo section share
/// this one value, so the value cannot drift apart between them.
public let openTestudoDownloadURL = URL(string: "https://example.test/opentestudo")!

/// Composes the agent over the stub model through the public
/// `ComposedAgent.compose`, with its home in throwaway folders. The suites
/// that test the public composition share this one setup, so the setup
/// cannot drift apart between them.
///
/// - Parameters:
///   - name: The bare dotfolder name of the host.
///   - label: The directory label, so a leftover directory says where it
///     came from.
///   - workspace: The working directory of the composition, or `nil` (the
///     default) for a new throwaway directory. A caller that must use the
///     same directory after the composition gives it here.
///   - home: The home to give to the composition, or `nil` (the default) for
///     a new custom home in throwaway folders (``AgentHomeFixture``). A
///     caller that writes into the home, or tests the XDG preset, gives it
///     here.
///   - secretStore: The store to give to the composition, or `nil` (the
///     default) for the default store of the library.
///   - userDeviceTokens: The bearer tokens of the devices of the user to give
///     to the composition (ACPA-5b). None by default.
///   - environment: The environment of the composition, below the key of the
///     defaults layer. Empty by default.
///   - mode: The tool mode to give to the composition. `.open` by default,
///     the mode of the `acp-agent` CLI.
///   - sandboxProbe: The probe that tells the composition if the process is
///     sandboxed. The default reads the test process, which is not
///     sandboxed. A suite that tests the check of the mode gives
///     `.fixed(_:)`.
///   - openTestudoDownloadURL: The download URL of OpenTestudo to give to
///     the composition, or `nil` (the default) for none.
///   - agentName: The name of the agent to give to the composition, or
///     `nil` (the default) for none.
///   - modelStorage: The reader of the model storage of the `models`
///     endpoint, or `nil` (the default) for a `ModelStorage` over the model
///     cache of the home in offline mode: it reads only the disk, and sends
///     no Hub request.
///   - profileFitSource: The fit source of the choice of the default
///     profile, or `nil` (the default) for the stub router of the
///     composition.
///   - marketplaceLaunch: The sync of the marketplaces at launch. It gets each step of the
///     sync. The default is a sync that shows no step.
///   - modelLoader: The loader of the models of the router, or `nil` (the default) for the
///     echo model of the stub path. Give `makeScriptedModelLoader(script:templateCheck:)` to
///     compose over the scripted model.
///   - ruleJudgeModel: The judge of the rules. The default is ``NoMatchRuleJudgeModel``, a
///     judge that says that no rule applies, as `makeStubAgent` gives: a test that is not about
///     the rules does not depend on the decision slot of the stub profile as a judge. A test of the
///     rules gives its own judge, or `nil` for the decision slot of the profile.
/// - Returns: The composition.
/// - Throws: `DotfolderNameError` when `name` is refused, the write error of
///   the defaults layer, or whatever the composition throws.
public func composeStubAgent(
  name: String,
  label: String,
  workspace: URL? = nil,
  home: AgentHome? = nil,
  secretStore: (any SecretStore)? = nil,
  userDeviceTokens: Set<String> = [],
  environment: [String: String] = [:],
  mode: ToolMode = .open,
  sandboxProbe: SandboxProbe = .live,
  openTestudoDownloadURL: URL? = nil,
  agentName: String? = nil,
  modelStorage: (any ModelStorageSource)? = nil,
  profileFitSource: (any ProfileFitEstimating)? = nil,
  marketplaceLaunch: MarketplaceLaunchSync = MarketplaceLaunchSync(),
  modelLoader: (any ModelLoader)? = nil,
  ruleJudgeModel: (any DecisionModel)? = NoMatchRuleJudgeModel()
) async throws -> ComposedAgent {
  let workspace = workspace ?? makeResolvedDirectory(label: "\(label)-repo")
  let home = home ?? AgentHomeFixture.make(label: label)
  let composed = try await ComposedAgent.compose(
    name: DotfolderName(name),
    workingDirectory: workspace,
    home: home,
    mode: mode,
    sandboxProbe: sandboxProbe,
    openTestudoDownloadURL: openTestudoDownloadURL,
    agentName: agentName,
    environment: try StubAgentDefaultsLayer.makeEnvironment(name: name, base: environment),
    modelSource: .stub,
    secretStore: secretStore,
    userDeviceTokens: userDeviceTokens,
    modelStorage: modelStorage ?? offlineModelStorage(of: home),
    marketplaceLaunch: marketplaceLaunch,
    defaultProfileListing: FakeDefaultProfileListing.fixture,
    profileFitSource: profileFitSource,
    modelLoader: modelLoader,
    ruleJudgeModel: ruleJudgeModel)
  // As for an agent of `makeStubAgent`: the trait of the test shuts the agent down after the
  // test, so each watch of the agent stops on the close path of the product and not on its
  // release (card ^qytf60q). A suite with no trait has no check of the watched folders, and
  // there is nothing to register with.
  HarnessRegistry.current?.endAfterTheTest(composed.agent)
  return composed
}

/// The model storage of a test: a `ModelStorage` over the model cache of
/// `home` in offline mode. It reads only the disk, and sends no Hub request.
///
/// - Parameter home: The home of the agent.
/// - Returns: The storage.
public func offlineModelStorage(of home: AgentHome) -> ModelStorage {
  ModelStorage(cacheDirectory: home.modelCacheDirectory, offline: true)
}

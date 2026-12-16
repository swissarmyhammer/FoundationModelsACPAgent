import Foundation
import FoundationModelsACPAgent
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing

/// The error the failing loader throws, with one fixed readable message a
/// test can look for in the reported error.
struct ScriptedLoadFailure: Error, CustomStringConvertible {
  /// The one message every scripted failure carries.
  static let message = "the scripted loader refuses to load"

  var description: String { Self.message }
}

/// A loader that fails every load, so a test observes the error report of
/// the resolve path. It downloads nothing and touches no network.
struct FailingModelLoader: ModelLoader {
  func loadLLM(
    ref: ModelRef,
    slot: ModelSlot,
    context: Int,
    kvCache: KVCacheQuantization?,
    reporting: @escaping @Sendable (DownloadProgress) -> Void
  ) async throws -> any LoadedLLMContainer {
    throw ScriptedLoadFailure()
  }

  func loadEmbedder(
    ref: ModelRef,
    slot: ModelSlot,
    reporting: @escaping @Sendable (DownloadProgress) -> Void
  ) async throws -> any LoadedEmbeddingContainer {
    throw ScriptedLoadFailure()
  }

  func preload(container: any LoadedModelContainer) async throws {}
}

/// Profile resolution: the mapping from the
/// `profile` config key to Router's `ProfileDefinition`, the resolution at agent construction over a scripted
/// loader, the readable failure report, and the strongly held resident
/// profile.
@Suite(.closesHarnesses) struct ProfileResolutionTests {
  /// The dotfolder name each test resolves against.
  static let dotfolderWord = "coding"

  /// A throwaway cache directory for one router.
  ///
  /// - Parameter role: The directory's role inside this suite.
  /// - Returns: The created directory.
  private static func makeCacheDirectory(role: String) -> URL {
    makeResolvedDirectory(label: "ProfileResolutionTests-\(role)")
  }

  /// An agent through the shared `makeStubAgent` factory, constructed
  /// with the in-code default configuration.
  ///
  /// - Parameter loader: The loader the router loads through.
  /// - Returns: The constructed agent.
  /// - Throws: Whatever agent construction throws.
  private static func makeAgent(
    loader: any ModelLoader = StubModelLoader()
  ) async throws -> RoutedACPAgent {
    try await makeStubAgent(
      name: dotfolderWord,
      cacheDirectory: makeCacheDirectory(role: "cache"),
      loader: loader)
  }

  // MARK: - The mapping

  /// The definition of a loaded profile has the name of the selected
  /// profile.
  @Test func theDefinitionHasTheNameOfTheProfile() throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadProjectConfig("profile: small\n")

    #expect(loaded.configuration.profile.definition?.name == "small")
  }

  /// The definition is the profile that `profile` names: each slot, the
  /// description and the decision context come from its file.
  @Test func theDefinitionIsTheSelectedProfile() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    let loaded = try fixture.loadProjectConfig("profile: small\n")

    let definition = try #require(loaded.configuration.profile.definition)

    let small = try ProfileMarketplaceFixture.profile(named: "small")
    #expect(definition.description == small.description)
    #expect(definition.standard == small.standard)
    #expect(definition.flash == small.flash)
    #expect(definition.embedding == small.embedding)
    #expect(definition.decision == small.decision)
    #expect(definition.decisionContext == small.decisionContext)
  }

  /// A default profile has no context key, because the context size comes
  /// from the model. So the definition has `nil`, and the ladder applies.
  @Test func contextStaysNilSoTheLadderApplies() throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadProjectConfig("profile: small\n")

    #expect(try #require(loaded.configuration.profile.definition).context == nil)
  }

  /// A profile that the loader did not read has no definition: the agent
  /// has no compiled profile and Router has no default standard model
  /// (D226).
  @Test func anUnreadProfileHasNoDefinition() {
    #expect(ProfileConfiguration(name: "custom").definition == nil)
  }

  /// A profile that the loader did not read is not available.
  @Test func anUnreadProfileIsUnavailable() {
    #expect(ProfileConfiguration(name: "custom").isUnavailable)
  }

  /// A profile that the loader did not read does not resolve: the error
  /// is the error of a profile that no layer has, and never a default
  /// model.
  @Test func anUnreadProfileDoesNotResolve() async {
    let router = EchoModel.makeRouter(cacheDirectory: Self.makeCacheDirectory(role: "unread"))
    let progress = await ResolutionProgress()

    do {
      _ = try await ProfileConfiguration(name: "custom").resolveResident(
        router: router, reporting: progress)
      Issue.record("expected a ProfileResolutionError")
    } catch {
      #expect(
        error.description
          == "profile \"custom\" did not resolve: no layer has a file of the profile; no profile "
          + "file was read")
    }
  }

  /// A profile that no layer has does not resolve, and the error names the
  /// profile and the marketplace.
  @Test func anUnavailableProfileDoesNotResolve() async throws {
    let loaded = try ConfigurationLoaderTests.Fixture(userProfiles: false).loadProjectConfig(
      "tools:\n  marketplaces: []\n")
    let router = EchoModel.makeRouter(cacheDirectory: Self.makeCacheDirectory(role: "unavailable"))
    let progress = await ResolutionProgress()

    do {
      _ = try await loaded.configuration.profile.resolveResident(router: router, reporting: progress)
      Issue.record("expected a ProfileResolutionError")
    } catch {
      #expect(error.profileName == "small")
      #expect(
        error.description.hasPrefix(
          "profile \"small\" did not resolve: no layer has a file of the profile; only the "
            + "marketplace \"\(ToolsConfiguration.defaultMarketplaceURL)\" gives default profiles, and "
            + "\"tools.marketplaces\" of "))
      #expect(error.description.contains("does not list it; add \"- url: "))
    }
  }

  // MARK: - Construction

  /// Agent construction with the in-code default configuration resolves
  /// through the scripted loader, and the resident profile carries the
  /// name of the default profile as its definition name.
  @Test func constructionResolvesThroughTheScriptedLoader() async throws {
    let agent = try await Self.makeAgent()

    #expect(agent.residentProfile.definitionName == "large")
  }

  /// A scripted resolution failure surfaces as a `ProfileResolutionError`
  /// whose message names the profile and carries the underlying reason.
  @Test func scriptedResolutionFailureReportsAReadableMessage() async throws {
    do {
      _ = try await Self.makeAgent(loader: FailingModelLoader())
      Issue.record("expected a ProfileResolutionError")
    } catch let error as ProfileResolutionError {
      #expect(error.description.contains("large"))
      #expect(error.description.contains(ScriptedLoadFailure.message))
    } catch {
      Issue.record("expected a ProfileResolutionError, got \(error)")
    }
  }

  /// The agent holds the resident profile strongly: a second session
  /// still constructs after the first one was closed and dropped, so no
  /// `makeSession` precondition fired and the profile stayed alive.
  @Test func theResidentProfileSurvivesTwoSequentialSessions() async throws {
    let agent = try await Self.makeAgent()

    let firstSession = Self.makeStandardSession(of: agent)
    #expect(firstSession.profile === agent.residentProfile)
    await firstSession.close()

    let secondSession = Self.makeStandardSession(of: agent)
    #expect(secondSession.profile === agent.residentProfile)
    await secondSession.close()
  }

  /// Makes a session on the standard slot of the resident profile of `agent`.
  ///
  /// The session has no working directory (`nil` on purpose): it runs no tool, so no tool
  /// reads a folder.
  ///
  /// - Parameter agent: The agent whose resident profile makes the session.
  /// - Returns: The session.
  private static func makeStandardSession(of agent: RoutedACPAgent) -> any RoutedSession {
    agent.residentProfile.standard.makeSession(
      workingDirectory: nil, inlineSettleGrace: CatalogContext.defaultInlineSettleGrace,
      correctiveRetryCap: nil, personNoticeSink: DroppingPersonNoticeSink())
  }
}

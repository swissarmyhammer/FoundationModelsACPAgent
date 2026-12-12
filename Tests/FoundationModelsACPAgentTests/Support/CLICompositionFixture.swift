import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter

@testable import FoundationModelsACPAgent
@testable import acp_agent

// MARK: - The shared CLI composition fixture (cli-plan.md §4, §5.10)
//
// `RunCommandTests` and `InterruptTests` both drive `RunPrompt` against an
// `AgentComposition.Composed` whose model is scripted. The construction
// is the same for both — a stub agent under the CLI's own dotfolder
// name, with every root in a throwaway directory — so it stands here
// once, and the two suites cannot drift apart.

/// The composition of one CLI prompt, over a model the test wrote.
enum CLICompositionFixture {
  /// Composes over a model that plays `script`, so a prompt gives a text
  /// the test wrote. Nothing downloads and nothing
  /// loads.
  ///
  /// - Parameters:
  ///   - script: The steps the model plays on every pass.
  ///   - label: The directory label, so a leftover directory says where
  ///     it came from.
  /// - Returns: The composition, over the stub model path.
  /// - Throws: Whatever the agent construction throws.
  static func scripted(
    script: [ScriptedPassStep], label: String
  ) async throws -> AgentComposition.Composed {
    try await make(loader: makeScriptedModelLoader(script: script), label: label)
  }

  /// The three roots of a composition. Two compositions that share them stand for two processes
  /// of the CLI on the same machine: the second one finds the sessions that the first one
  /// recorded. A shut down agent makes no session (card ^m1wzv1c), so a test that resumes a
  /// session of an earlier run composes again over the same roots.
  struct Roots {
    /// The cache of the models.
    let cache: URL

    /// The recordings of the sessions.
    let recordings: URL

    /// The user layer of the settings.
    let user: URL

    /// Makes the roots in throwaway directories.
    ///
    /// - Parameter label: The directory label, so a leftover directory says where it came from.
    init(label: String) {
      cache = makeResolvedDirectory(label: "\(label)-cache")
      recordings = makeResolvedDirectory(label: "\(label)-recordings")
      user = makeResolvedDirectory(label: "\(label)-user")
    }
  }

  /// Composes over `loader` under the CLI's own dotfolder name, with
  /// every root in a throwaway directory.
  ///
  /// - Parameters:
  ///   - loader: The model loader the agent resolves against.
  ///   - label: The directory label, so a leftover directory says where
  ///     it came from.
  ///   - roots: The roots of the composition, or `nil` for new throwaway directories.
  /// - Returns: The composition, over the stub model path.
  /// - Throws: Whatever the agent construction throws.
  static func make(
    loader: any ModelLoader, label: String, roots: Roots? = nil
  ) async throws -> AgentComposition.Composed {
    let roots = roots ?? Roots(label: label)
    let agent = try await makeStubAgent(
      name: AgentComposition.dotfolderName,
      cacheDirectory: roots.cache,
      recordingsDirectory: roots.recordings,
      userDirectory: roots.user,
      loader: loader)
    return AgentComposition.Composed(
      agent: agent, modelSource: .stub, configuration: StubProfileConfiguration.configuration)
  }
}

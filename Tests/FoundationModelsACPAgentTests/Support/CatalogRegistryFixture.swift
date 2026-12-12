import FolderWatch
import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsMultitool

@testable import FoundationModelsACPAgent

/// The shared build of the catalog registry of a session over one
/// working directory and one configuration. `FilesExcludeTests`,
/// `ShellCompositionTests`, `TerminalStreamTests` and `TierTwoTests`
/// compose their tools through the same door, so the setup lives here
/// once, in the pattern of ``FilesVerbSupport``.
///
/// Each suite keeps its own configuration setup and gives the result to
/// this fixture.
enum CatalogRegistryFixture {
  /// The label of the throwaway cache directory of the stub profile.
  private static let cacheLabel = "CatalogRegistryFixture-cache"

  /// Builds the catalog registry of a session over `workingDirectory`
  /// with `configuration`, and returns all that the build gives. The
  /// context comes from
  /// ``makeContext(workingDirectory:configuration:mode:sandboxProbe:agentConflictVersions:folderWatcher:)``.
  ///
  /// - Parameters:
  ///   - workingDirectory: The session working directory.
  ///   - configuration: The configuration under test.
  ///   - mode: The tool mode of the session. `.open` by default.
  /// - Returns: The built registry, with its pool and its stream.
  /// - Throws: Whatever the profile resolve or the registry build throws.
  static func makeBuiltRegistry(
    workingDirectory: URL, configuration: AgentConfiguration, mode: ToolMode = .open
  ) async throws -> FoundationModelsACPAgent.ToolCatalog.BuiltRegistry {
    try await FoundationModelsACPAgent.ToolCatalog.makeRegistry(
      context: makeContext(
        workingDirectory: workingDirectory, configuration: configuration, mode: mode))
  }

  /// Makes the catalog context of a session over `workingDirectory` with
  /// `configuration`, and builds nothing.
  ///
  /// The stub profile gets a new cache directory for each context. The
  /// environment is empty, so the context does not read the API keys of
  /// the machine that runs the tests.
  ///
  /// - Parameters:
  ///   - workingDirectory: The session working directory.
  ///   - configuration: The configuration under test.
  ///   - mode: The tool mode of the session. `.open` by default.
  ///   - sandboxProbe: The sandbox probe of the session. `.live` by default.
  ///   - agentConflictVersions: The conflict source of the agent registry.
  ///     The default, ``InertConflictVersionSource``, adds no file presenter.
  ///   - folderWatcher: The folder watcher of the host, or `nil` (the default) for no watch:
  ///     the agent registry then follows no change.
  /// - Returns: The catalog context.
  /// - Throws: Whatever the profile resolve or the settings folders throw.
  static func makeContext(
    workingDirectory: URL, configuration: AgentConfiguration, mode: ToolMode = .open,
    sandboxProbe: SandboxProbe = .live,
    agentConflictVersions: any AgentConflictVersionSource = InertConflictVersionSource(),
    folderWatcher: FolderWatcher? = nil
  ) async throws -> CatalogContext {
    CatalogContext(
      workingDirectory: workingDirectory,
      configuration: configuration,
      profile: try await makeStubProfile(
        cacheDirectory: makeResolvedDirectory(label: cacheLabel)),
      settingsFolders: try SettingsFoldersFixture.make(label: cacheLabel),
      mode: mode,
      sandboxProbe: sandboxProbe,
      environment: [:],
      folderWatcher: folderWatcher,
      agentConflictVersions: agentConflictVersions, personNoticeSink: DroppingPersonNoticeSink())
  }

  /// Builds the catalog registry of a session over `workingDirectory`
  /// with `configuration`, and returns only the registry.
  ///
  /// - Parameters:
  ///   - workingDirectory: The session working directory.
  ///   - configuration: The configuration under test.
  /// - Returns: The built registry.
  /// - Throws: Whatever the profile resolve or the registry build throws.
  static func makeRegistry(
    workingDirectory: URL, configuration: AgentConfiguration
  ) async throws -> MultiTool.Registry {
    try await makeBuiltRegistry(
      workingDirectory: workingDirectory, configuration: configuration
    ).registry
  }
}

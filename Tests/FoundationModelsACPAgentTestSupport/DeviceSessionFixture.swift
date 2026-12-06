import Foundation
import FoundationModelsACP
import FoundationModelsACPAgent
import FoundationModelsExtras

/// One stub agent with one recording `userDevice` connection and one session
/// on it, in a new working folder.
///
/// It is the one maker of that setup. A suite fixture that adds more — the
/// calls of one endpoint, a settings folder of its own — calls
/// ``make(label:mode:userDirectory:projectYAML:files:)`` and keeps only its
/// own parts. A suite fixture that makes its own agent calls
/// ``open(on:workingDirectory:)``.
public struct DeviceSessionFixture: Sendable {
  /// The `userDevice` connection.
  public let harness: AgentClientHarness

  /// The session that ``harness`` opened.
  public let sessionId: SessionId

  /// The working folder of ``sessionId``.
  public let workingDirectory: URL

  /// The agent under test: the agent of ``harness``.
  public var agent: RoutedACPAgent { harness.agent }

  /// Makes the agent, writes the project layer and the files of the working
  /// folder, binds one recording connection, initializes it and opens one
  /// session.
  ///
  /// - Parameters:
  ///   - label: The prefix that names the throwaway folders.
  ///   - mode: The tool mode of the agent. `.open` by default. The sandbox
  ///     probe of the agent agrees with the mode: it tells the agent that
  ///     the process is sandboxed only in the `sandboxed` mode.
  ///   - userDirectory: The synced root of the home of the agent, or `nil`
  ///     (the default) for a new throwaway folder.
  ///   - projectYAML: The project `config.yaml` of the working folder, or
  ///     `nil` (the default) for no file.
  ///   - files: The text of each file of the working folder, by name. None
  ///     by default.
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent, the writes or the wire throws.
  public static func make(
    label: String,
    mode: ToolMode = .open,
    userDirectory: URL? = nil,
    projectYAML: String? = nil,
    files: [String: String] = [:]
  ) async throws -> DeviceSessionFixture {
    let workingDirectory = makeResolvedDirectory(label: "\(label)-cwd")
    try writeWorkingFolder(projectYAML: projectYAML, files: files, in: workingDirectory)
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(label)-cache"),
      userDirectory: userDirectory,
      mode: mode, sandboxProbe: .fixed(mode == .sandboxed))
    return try await open(on: agent, workingDirectory: workingDirectory)
  }

  /// Binds one recording connection to an agent, initializes it and opens
  /// one session.
  ///
  /// - Parameters:
  ///   - agent: The agent.
  ///   - workingDirectory: The working folder of the session. It must exist.
  /// - Returns: The fixture.
  /// - Throws: Whatever the wire throws.
  public static func open(
    on agent: RoutedACPAgent, workingDirectory: URL
  ) async throws -> DeviceSessionFixture {
    let harness = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let response = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: workingDirectory))
    return DeviceSessionFixture(
      harness: harness, sessionId: response.sessionId, workingDirectory: workingDirectory)
  }

  /// Writes the project layer and the files of a working folder.
  ///
  /// - Parameters:
  ///   - projectYAML: The project `config.yaml`, or `nil` for no file.
  ///   - files: The text of each file, by name.
  ///   - workingDirectory: The working folder.
  /// - Throws: The directory-creation or write error.
  private static func writeWorkingFolder(
    projectYAML: String?, files: [String: String], in workingDirectory: URL
  ) throws {
    if let projectYAML {
      try ConfigFileFixture.write(
        projectYAML,
        in: workingDirectory.appendingPathComponent(
          ".\(AgentClientHarness.dotfolderName)", isDirectory: true))
    }
    for (name, text) in files {
      try TestFileFixture.write(text, named: name, in: workingDirectory)
    }
  }
}

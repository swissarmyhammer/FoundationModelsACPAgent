import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// A resume does not silently change the agent of the session when the recorded catalog agent
/// is there but cannot be read (card ^ex3dcwd).
///
/// The record of a session names its agent (``SessionAgentChoice``). A resume reads that agent
/// from the catalog. An agent that is gone keeps the fallback: the session gets the agent of a
/// new session, and a warning goes to the log. An agent whose file is there but cannot be read
/// (a placeholder of a sync engine, no permission, a failed coordinated read) is not gone: the
/// resume gives the coded error ``RequestError/unreadableSessionAgentCode`` to the client, as a
/// session open does for the `AGENT.md` of the working directory (card ^bzk6xe7).
@Suite(.closesHarnesses) struct RecordedAgentUnreadableTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RecordedAgentUnreadableTests"

  /// The id of the recorded agent.
  private static let agentId = "worker"

  /// Bytes that are not UTF-8 text, so the load cannot read the file as an agent document.
  private static let invalidText = Data([0xFF, 0xFE, 0xFD])

  // MARK: - An agent that cannot be read

  /// A recorded `agent` option whose catalog file cannot be read gives the coded error.
  @Test
  func anUnreadableRecordedOptionAgentGivesTheCodedError() async throws {
    let error = try await Self.restoreError(source: .option, name: "option")

    #expect(jsonObject(of: error.data)?["code"] == .string(RequestError.unreadableSessionAgentCode))
  }

  /// A recorded default agent of the catalog whose file cannot be read gives the coded error.
  @Test
  func anUnreadableRecordedDefaultAgentGivesTheCodedError() async throws {
    let error = try await Self.restoreError(
      source: .defaultAgent, name: "default", agentId: AgentCatalog.defaultAgentID)

    #expect(jsonObject(of: error.data)?["code"] == .string(RequestError.unreadableSessionAgentCode))
  }

  /// The error is of the internal error kind, as the error of the `AGENT.md` of the working
  /// directory.
  @Test
  func theErrorOfAnUnreadableRecordedAgentIsOfTheInternalErrorKind() async throws {
    let error = try await Self.restoreError(source: .option, name: "kind")

    #expect(error.code == .internalError)
  }

  // MARK: - An agent that is gone

  /// A recorded agent that the catalog does not have keeps the fallback: the agent of a new
  /// session.
  @Test
  func aGoneRecordedAgentKeepsTheFallback() async throws {
    let layer = makeResolvedDirectory(label: "\(Self.label)-gone-layer")
    let registry = AgentRegistry(
      layers: [DotfolderStack.Layer(source: .user, root: layer)], watchService: nil)
    try await registry.load()

    let restored = try await SessionAgentResolution.restore(
      SessionAgentChoice(id: Self.agentId, source: .option), catalog: registry.catalog(),
      workingDirectory: makeResolvedDirectory(label: "\(Self.label)-gone-cwd"),
      layerRoots: [layer])

    #expect(restored.choice == SessionAgentChoice(id: AgentCatalog.defaultAgentID, source: .defaultAgent))
  }

  // MARK: - Helpers

  /// Loads a catalog whose agent file cannot be read, and gives the error of the restore of a
  /// session that recorded that agent.
  ///
  /// - Parameters:
  ///   - source: The recorded source of the agent.
  ///   - name: The label of the folders.
  ///   - agentId: The id of the recorded agent. The default is ``agentId``.
  /// - Returns: The error of the restore.
  /// - Throws: The error of the write or of the load, or a failed requirement when the catalog
  ///   holds no diagnostic of an unreadable file, or when the restore gives no `RequestError`.
  private static func restoreError(
    source: SessionAgentSource, name: String, agentId: String = agentId
  ) async throws -> RequestError {
    let layer = makeResolvedDirectory(label: "\(label)-\(name)-layer")
    // The agent folder form of a local layer (`<id>/AGENT.md`, or the root `AGENT.md` for the
    // default agent) is the form that the load reads as a document that can be missing or
    // unreadable. Bytes that are not UTF-8 give the diagnostic `NOT_LOCAL`, as a placeholder of a
    // sync engine does.
    let folder =
      agentId == AgentCatalog.defaultAgentID
      ? layer : layer.appendingPathComponent(agentId, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try invalidText.write(to: folder.appendingPathComponent(AgentFolderFixture.documentName))
    let registry = AgentRegistry(
      layers: [DotfolderStack.Layer(source: .user, root: layer)], watchService: nil)
    try await registry.load()
    let catalog = registry.catalog()
    try #require(
      catalog.diagnostics.contains { $0.code == .failedRead || $0.code == .notLocal },
      "the fixture must give an agent file that cannot be read")

    let error = await #expect(throws: RequestError.self) {
      _ = try await SessionAgentResolution.restore(
        SessionAgentChoice(id: agentId, source: source), catalog: catalog,
        workingDirectory: makeResolvedDirectory(label: "\(label)-\(name)-cwd"),
        layerRoots: [layer])
    }
    return try #require(error)
  }
}

import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsCodeContext
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The `codeContext` endpoint of each session through the GraphQL tunnel:
/// the code intelligence of the files of the session folder
/// (FoundationModelsCodeContext `CodeContextGraph`).
///
/// The endpoint is on only when the tool mode is `open` and the
/// `tools.codeContext` section is on. The defaults layer of a stub agent
/// turns the section off, thus a test that needs the endpoint turns the
/// section on in the project layer of its working folder. A `userDevice`
/// connection opens one session and reads the endpoint list or calls the
/// endpoint with that session.
@Suite(.closesHarnesses) struct CodeContextEndpointTests {
  /// The project `config.yaml` that turns the code context section on, with
  /// no language server install and no embedder, so the session starts
  /// nothing more than the index.
  private static let codeContextOnYAML =
    "tools:\n  codeContext:\n    autoInstall: false\n    semanticSearch: false\n"

  /// The source file that the symbols test writes in the working folder.
  private static let sourceFileName = "Answer.swift"

  /// The text of ``sourceFileName``: one function.
  private static let sourceText = "func answer() -> Int { 42 }\n"

  /// The name of the one symbol of ``sourceText``.
  private static let symbolName = "answer"

  /// The query of the symbols of ``sourceFileName``.
  private static let symbolsQuery = "query { symbols(path: \"\(sourceFileName)\") { name } }"

  /// In the `open` mode with the section on, the endpoint list has `codeContext`.
  @Test
  func theOpenModeWithTheSectionOnListsTheEndpoint() async throws {
    let fixture = try await CodeContextFixture.make(
      label: "CodeContextEndpointTests-open", mode: .open, projectYAML: Self.codeContextOnYAML)

    let names = try await fixture.endpointNames()

    #expect(names.contains(CodeContextGraph.endpointName))
  }

  /// `symbols(path:)` gives the symbols of a file of the session folder.
  @Test
  func symbolsGivesTheSymbolsOfAFileOfTheFolder() async throws {
    let fixture = try await CodeContextFixture.make(
      label: "CodeContextEndpointTests-symbols", mode: .open, projectYAML: Self.codeContextOnYAML,
      files: [Self.sourceFileName: Self.sourceText])
    try await fixture.waitForFirstIndexPass()

    let result = try await fixture.execute(Self.symbolsQuery)

    #expect(Self.symbolNames(of: result) == [Self.symbolName])
  }

  /// In the `sandboxed` mode with the section on, the endpoint list has no
  /// `codeContext`.
  @Test
  func theSandboxedModeListsNoEndpoint() async throws {
    let fixture = try await CodeContextFixture.make(
      label: "CodeContextEndpointTests-sandboxed", mode: .sandboxed,
      projectYAML: Self.codeContextOnYAML)

    let names = try await fixture.endpointNames()

    #expect(!names.contains(CodeContextGraph.endpointName))
  }

  /// In the `open` mode with the section off, the endpoint list has no
  /// `codeContext`.
  @Test
  func theSectionOffListsNoEndpoint() async throws {
    let fixture = try await CodeContextFixture.make(
      label: "CodeContextEndpointTests-off", mode: .open, projectYAML: nil)

    let names = try await fixture.endpointNames()

    #expect(!names.contains(CodeContextGraph.endpointName))
  }

  /// The names of the `symbols` field of a result, in order.
  ///
  /// - Parameter result: The result of ``symbolsQuery``.
  /// - Returns: The names, or an empty list when the data has no symbols.
  private static func symbolNames(of result: SAH.GraphQL.ExecutionResult) -> [String] {
    guard case .array(let symbols)? = jsonObject(of: result.data)?["symbols"] else {
      return []
    }
    return symbols.compactMap { jsonString(of: jsonObject(of: $0)?["name"]) }
  }
}

/// One agent in one tool mode, with one `userDevice` connection and one
/// session on it.
private struct CodeContextFixture {
  /// The `userDevice` connection.
  let harness: AgentClientHarness

  /// The session that ``harness`` opened.
  let sessionId: SessionId

  /// Makes the agent, writes the project layer and the files of the working
  /// folder, binds one connection and opens one session.
  ///
  /// - Parameters:
  ///   - label: The prefix that names the throwaway folders.
  ///   - mode: The tool mode of the agent.
  ///   - projectYAML: The project `config.yaml`, or `nil` for no file.
  ///   - files: The text of each file of the working folder, by name. None
  ///     by default.
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent, the writes or the wire throws.
  static func make(
    label: String, mode: ToolMode, projectYAML: String?, files: [String: String] = [:]
  ) async throws -> CodeContextFixture {
    let cwd = makeResolvedDirectory(label: "\(label)-cwd")
    if let projectYAML {
      try ConfigFileFixture.write(
        projectYAML,
        in: cwd.appendingPathComponent(".\(AgentClientHarness.dotfolderName)", isDirectory: true))
    }
    for (name, text) in files {
      try TestFileFixture.write(text, named: name, in: cwd)
    }
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(label)-cache"),
      mode: mode, sandboxProbe: .fixed(mode == .sandboxed))
    let harness = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let response = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: cwd))
    return CodeContextFixture(harness: harness, sessionId: response.sessionId)
  }

  /// The names of the endpoints that `_sah/graphql/endpoints` lists.
  ///
  /// - Returns: The names, in list order.
  /// - Throws: Whatever the wire throws.
  func endpointNames() async throws -> [String] {
    try await harness.connection.callExtensionMethod(
      SAH.GraphQL.Method.endpoints, SAH.GraphQL.EndpointsRequest(),
      returning: SAH.GraphQL.EndpointsResponse.self
    ).endpoints.map(\.name)
  }

  /// Waits for the first index pass of the code context of the session.
  ///
  /// - Throws: When the session has no code context lease.
  func waitForFirstIndexPass() async throws {
    let entry = try #require(await harness.agent.sessions[sessionId])
    let lease = try #require(entry.surface.codeContextLease)
    await lease.context.waitForFirstIndexPass()
  }

  /// Sends one `_sah/graphql/execute` call to the `codeContext` endpoint of
  /// the session.
  ///
  /// - Parameter query: The document.
  /// - Returns: The result of the call.
  /// - Throws: Whatever the wire throws.
  func execute(_ query: String) async throws -> SAH.GraphQL.ExecutionResult {
    try await harness.connection.callExtensionMethod(
      SAH.GraphQL.Method.execute,
      SAH.GraphQL.ExecuteRequest(
        endpoint: CodeContextGraph.endpointName, sessionId: sessionId, query: query,
        variables: nil),
      returning: SAH.GraphQL.ExecutionResult.self)
  }
}

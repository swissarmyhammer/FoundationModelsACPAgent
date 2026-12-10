import Foundation
import FoundationModelsACPAgentTestJudge
import FoundationModelsACPAgentTestSupport
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The judge that matches no rule (``NoMatchRuleJudgeModel``) is test code: it lives in the
/// test-support product `FoundationModelsACPAgentTestJudge`, which only a test target and the
/// UI-test target of an app link. The main library holds no copy of it, so a Release binary
/// that links the library has no judge that turns the rules off. The stub composition of the
/// test support still gives it by default.
@Suite(.closesHarnesses) struct TestJudgeProductTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "TestJudgeProductTests"

  /// The name of the test-support module and product of the judge.
  private static let testJudgeModuleName = "FoundationModelsACPAgentTestJudge"

  /// The name of the judge type.
  private static let judgeTypeName = "NoMatchRuleJudgeModel"

  /// The folder of the sources of the main library target.
  private static var libraryFolderURL: URL {
    DocumentationSyncTests.repositoryRootURL.appendingPathComponent("Sources/FoundationModelsACPAgent")
  }

  /// The text of each Swift file under the main library target, by its path.
  ///
  /// - Returns: The text of each file.
  /// - Throws: The read error of a file.
  private static func librarySources() throws -> [String: String] {
    let enumerator = FileManager.default.enumerator(
      at: libraryFolderURL, includingPropertiesForKeys: nil)
    var sources: [String: String] = [:]
    while let url = enumerator?.nextObject() as? URL {
      guard url.pathExtension == "swift" else { continue }
      sources[url.path] = try String(contentsOf: url, encoding: .utf8)
    }
    return sources
  }

  /// The judge type is in the test-support module, not in the main library.
  @Test func theJudgeTypeIsInTheTestJudgeModule() {
    #expect(String(reflecting: NoMatchRuleJudgeModel.self) == "\(Self.testJudgeModuleName).\(Self.judgeTypeName)")
  }

  /// No file of the main library target declares the judge, or imports the test-support module.
  @Test func noFileOfTheLibraryDeclaresTheJudge() throws {
    let sources = try Self.librarySources()
    #expect(!sources.isEmpty)
    let declaration = /(struct|class|enum|actor)\s+NoMatchRuleJudge(Model|Executor)\b/
    let declaring = sources.filter { $0.value.contains(declaration) }.keys.sorted()
    let importing = sources.filter { $0.value.contains("import \(Self.testJudgeModuleName)") }.keys.sorted()
    #expect(declaring.isEmpty, "\(declaring)")
    #expect(importing.isEmpty, "\(importing)")
  }

  /// The manifest publishes the test-support product, and the main library target does not
  /// depend on its target.
  @Test func theMainTargetDoesNotDependOnTheTestJudgeTarget() throws {
    let manifest = try String(
      contentsOf: DocumentationSyncTests.repositoryRootURL.appendingPathComponent("Package.swift"),
      encoding: .utf8)
    #expect(manifest.contains(#"private let testJudgeTargetName = "\(packageName)TestJudge""#))
    #expect(manifest.contains(".library(name: testJudgeTargetName, targets: [testJudgeTargetName])"))
    // The main target is the first target of the manifest: its declaration runs from its name
    // to the name of the next target, the C shim.
    let targets = try #require(manifest.range(of: "\n    targets: [\n"))
    let start = try #require(
      manifest.range(of: "name: packageName,", range: targets.upperBound..<manifest.endIndex))
    let end = try #require(
      manifest.range(of: "name: gitConfigIsolationTargetName,", range: start.upperBound..<manifest.endIndex))
    let mainTarget = manifest[start.upperBound..<end.lowerBound]
    #expect(mainTarget.contains("dependencies:"), "\(mainTarget)")
    #expect(!mainTarget.contains("testJudgeTargetName"), "\(mainTarget)")
  }

  /// A stub composition with no judge argument judges with the judge that matches no rule: a
  /// person's MCP server add with a secret header at a network address, which the builtin rule
  /// `secrets-out` sends to the judge, is not denied. The scripted flash slot of the stub
  /// profile cannot judge, so with no such default the gate would deny it.
  @Test func aStubCompositionGetsTheNoMatchJudgeByDefault() async throws {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(Self.label)-default",
      secretStore: InMemorySecretStore())
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(Self.label)-default-cwd"))
    let result = try await session.harness.execute(
      sessionId: session.sessionId,
      query:
        #"mutation { mcpServers { add(input: {id: "judge-default", url: "https://example.com/mcp", headerSecrets: [{name: "Authorization", value: "Bearer judge-default"}], enabled: false}) { __typename } } }"#)
    await session.harness.close()

    // The call reached the gate: the schema took the document.
    #expect(!result.errorCodes.contains("GRAPHQL_VALIDATION_FAILED"), "\(result.errorCodes)")
    #expect(!result.errorCodes.contains(RuleDeniedError.errorCode), "\(result.errorCodes)")
  }
}

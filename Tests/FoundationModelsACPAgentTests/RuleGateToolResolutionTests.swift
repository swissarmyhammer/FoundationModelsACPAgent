import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRules
import MCPTestServer
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsMultitool

/// The resolution of each tool that a session binds, as the rule gate sees it: the top-level
/// tools of the session (``RuleGateWork/work(ofToolCall:argumentsJSON:among:lookup:)``) and each
/// path of the `runCode` registry (the facts of Multitool for a call inside a snippet), with
/// the tools of a connected MCP server. The test reads the tools from the session at run time.
///
/// It prints one line for each tool and operation, with the prefix ``linePrefix``: `resolved`
/// with the operation and its facts, or `unresolved`. It checks that each top-level call that
/// does not resolve gets each fact (`RuleWork.unknownFacts`; the decision of the user, 2026-12-07).
@Suite(.closesHarnesses) struct RuleGateToolResolutionTests {
  /// The prefix of each line of the report.
  static let linePrefix = "RULE-GATE-RESOLUTION"

  /// The name of the loopback `mcp-test-server` of the client: the noun of its tools.
  private static let serverName = "resolutionLoopback"

  /// The client stdio server that runs the loopback `mcp-test-server`.
  ///
  /// - Returns: The server.
  /// - Throws: When the built `mcp-test-server` product is not found.
  private static func loopbackServer() throws -> FoundationModelsACP.MCPServer {
    .stdio(
      MCPServerStdio(
        command: AbsolutePath(rawValue: try BuiltProductLocator.mcpTestServerURL().path),
        name: serverName, args: [ServerMode.flagName, ServerMode.loopback.rawValue]))
  }

  /// Each top-level call that does not resolve gets each fact, and the report names each bound
  /// tool.
  @Test func eachUnresolvedTopLevelCallGetsEachFact() async throws {
    let prompts = try await ScriptedPromptFixture.make(
      script: [.textDelta("done"), .endPass], label: "RuleGateToolResolutionTests",
      mcpServers: [try Self.loopbackServer()])
    let session = try #require(await prompts.harness.agent.sessions[prompts.sessionId])
    let tools = session.surface.tools
    await prompts.close()

    let topLevel = TopLevelResolution(tools: tools)
    let lines = topLevel.lines() + RegistryResolution.lines(of: tools)
    print(lines.map { "\(Self.linePrefix) \($0)" }.joined(separator: "\n"))

    #expect(!topLevel.unresolvedWorks.isEmpty)
    for (name, work) in topLevel.unresolvedWorks {
      #expect(TopLevelResolution.isFailClosed(work), "\(name): \(work)")
    }
  }
}

/// The resolution of the top-level tools of a session by the host.
private struct TopLevelResolution {
  /// The top-level tools.
  let tools: [any FoundationModels.Tool]

  /// The lookup of the operations of ``tools``.
  let lookup: OperationLookup

  /// Makes the resolution of `tools`.
  ///
  /// - Parameter tools: The top-level tools of a session.
  init(tools: [any FoundationModels.Tool]) {
    self.tools = tools
    lookup = RuleGateWork.operationLookup(of: tools)
  }

  /// The work of a call of `tool` with `argumentsJSON`.
  ///
  /// - Parameters:
  ///   - tool: The name of the tool.
  ///   - argumentsJSON: The arguments.
  /// - Returns: The work.
  private func work(_ tool: String, _ argumentsJSON: String) -> RuleWork {
    RuleGateWork.work(ofToolCall: tool, argumentsJSON: argumentsJSON, among: tools, lookup: lookup)
  }

  /// The op text that no tool declares.
  private static let unknownOp = "no such operation"

  /// The arguments of a call with no argument.
  static let noArgumentsJSON = "{}"

  /// The arguments of a call with the op text `op`.
  ///
  /// - Parameter op: The op text.
  /// - Returns: The JSON text.
  private static func arguments(op: String) -> String {
    #"{"op":"\#(op)"}"#
  }

  /// The declared operations of `tool` that a model can call, or `[]` for a tool with none.
  ///
  /// - Parameter tool: The tool.
  /// - Returns: The operations.
  private static func operations(of tool: any FoundationModels.Tool) -> [OperationDescriptor] {
    OperationLookup.describing(RuleGateWork.resolvingTool(of: tool))?.modelOperationDescriptors
      ?? []
  }

  /// `true` when the host reads a call of `tool` by its kind, not by a declared operation:
  /// `runCode` is a snippet, `searchTools` only reads the catalog, and `graphql` reads or
  /// changes as its document says, with a check of each mutation field.
  ///
  /// - Parameter tool: The tool.
  /// - Returns: `true` for such a tool.
  private static func isReadByKind(_ tool: any FoundationModels.Tool) -> Bool {
    tool is MultiTool || tool is SearchToolsTool || tool is UnifiedGraphQLTool
  }

  /// The work of one call of each top-level tool that does not resolve: a call with an op that
  /// the tool does not declare, by tool name. A tool that the host reads by its kind
  /// (``isReadByKind(_:)``) has no such call.
  var unresolvedWorks: [(String, RuleWork)] {
    let arguments = Self.arguments(op: Self.unknownOp)
    return tools.filter { !Self.isReadByKind($0) }.compactMap { tool in
      let declared = (try? GeneratedContent(json: arguments)).flatMap {
        RuleGateWork.declaredOperation(of: tool.name, arguments: $0, in: lookup)
      }
      return declared == nil ? (tool.name, work(tool.name, arguments)) : nil
    }
  }

  /// `true` when `work` is a call that changes something with each fact.
  ///
  /// - Parameter work: The work.
  /// - Returns: `true` for a call that fails closed.
  static func isFailClosed(_ work: RuleWork) -> Bool {
    guard case .toolCall(_, _, _, let isReadOnly, let facts, _) = work else {
      return false
    }
    return !isReadOnly && facts == RuleWork.unknownFacts
  }

  /// One line for each declared operation of each top-level tool, and one line for each tool
  /// that the host reads by its kind or that has no operation that a model can call.
  ///
  /// - Returns: The lines.
  func lines() -> [String] {
    tools.flatMap { tool in
      guard !Self.isReadByKind(tool) else {
        return ["top-level \(tool.name): resolved by kind"]
      }
      let operations = Self.operations(of: tool)
      guard !operations.isEmpty else {
        return ["top-level \(tool.name): \(Self.describe(work(tool.name, Self.noArgumentsJSON)))"]
      }
      return operations.map { operation in
        "top-level \(tool.name) \(operation.opString): "
          + Self.describe(work(tool.name, Self.arguments(op: operation.opString)))
      }
    }
  }

  /// The text of a work for the report.
  ///
  /// - Parameter work: The work.
  /// - Returns: The text.
  private static func describe(_ work: RuleWork) -> String {
    switch work {
    case .toolCall(_, let op, _, let isReadOnly, let facts, _):
      let names = facts.map(\.rawValue).sorted().joined(separator: ",")
      return isFailClosed(work)
        ? "unresolved (op \(op ?? "none"))"
        : "resolved facts [\(names)] readOnly \(isReadOnly)"
    case .snippet, .shell, .mutation:
      return "resolved by kind"
    }
  }
}

/// The resolution of each path of the `runCode` registry by Multitool: the facts of a call
/// inside a snippet.
private enum RegistryResolution {
  /// One line for each path of the registry of the `runCode` tool among `tools`.
  ///
  /// - Parameter tools: The top-level tools of a session.
  /// - Returns: The lines.
  static func lines(of tools: [any FoundationModels.Tool]) -> [String] {
    guard let runCode = tools.compactMap({ $0 as? MultiTool }).first else {
      return ["registry: no runCode tool"]
    }
    return runCode.currentRegistry.tools.sorted { $0.key < $1.key }.map { path, tool in
      "registry \(path): \(describe(tool, path: path))"
    }
  }

  /// The text of one path of the registry for the report.
  ///
  /// - Parameters:
  ///   - tool: The tool of the path.
  ///   - path: The path.
  /// - Returns: The text.
  private static func describe(_ tool: any FoundationModels.Tool, path: String) -> String {
    let facts = InnerCallFacts.facts(of: tool, argumentsJSON: TopLevelResolution.noArgumentsJSON)
      .map(\.rawValue).sorted().joined(separator: ",")
    return "\(kind(of: tool, path: path)) facts [\(facts)]"
  }

  /// The kind of the facts of one path: where Multitool or the host reads them from.
  ///
  /// - Parameters:
  ///   - tool: The tool of the path.
  ///   - path: The path.
  /// - Returns: The kind.
  private static func kind(of tool: any FoundationModels.Tool, path: String) -> String {
    if [RuleGateWork.shellExecutePath, RuleGateWork.runCodePath, ToolCatalog.graphQLToolName]
      .contains(path)
    {
      return "resolved by the host by its path"
    }
    if InnerCallFacts.builtInFacts(of: tool) != nil {
      return "resolved built-in verb"
    }
    switch tool {
    case let single as any SingleOperationTool:
      return "resolved operation \(single.operation.opString)"
    case is MCPTool: return "resolved from the hints of the MCP server"
    case is GraphQLTool, is UnifiedGraphQLTool: return "resolved by the kind of its document"
    default: return "unresolved"
    }
  }
}

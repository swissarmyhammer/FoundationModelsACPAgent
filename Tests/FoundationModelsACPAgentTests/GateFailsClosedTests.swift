import Foundation
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsKanban
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The measure of the unknown-origin path (card ^5j5xn1p, the user's rule "the gate fails
/// closed"): one representative mutation of each group of the `sah` endpoint of a session runs on
/// the composed endpoint with NO `ToolContext` and NO viewer, and the test records what it got:
/// the code of each error, and whether the field gave data.
///
/// The test measures and does not decide: it asserts only that each mutation gave an answer. The
/// table is in the output of the test (`FAIL-CLOSED-TABLE`). `settings` and `models` are not
/// groups of `sah`: they are endpoints of their own, so the test runs their mutation on their own
/// endpoint, with no viewer, as the controls.
@Suite(.closesHarnesses) struct GateFailsClosedTests {
  /// One measured case.
  private struct Case {
    /// The group, or the endpoint for a control.
    let group: String

    /// The document.
    let mutation: String
  }

  /// The mutation of each group of `sah`. A trash of an id that does not exist reaches the
  /// resolver of the group only when no check refused it before; an add of a kanban task, of an
  /// MCP server that is off and of a file applies a change.
  private static let groupCases = [
    Case(group: "rules", mutation: #"mutation { rules { trash(input: {id: "no-such-rule"}) { __typename } } }"#),
    Case(group: "agents", mutation: #"mutation { agents { trash(input: {id: "no-such-agent"}) { __typename } } }"#),
    Case(
      group: "schedules",
      mutation: #"mutation { schedules { trash(input: {id: "no-such-schedule"}) { __typename } } }"#),
    Case(group: "skills", mutation: #"mutation { skills { trash(input: {id: "no-such-skill"}) { __typename } } }"#),
    Case(group: "kanban", mutation: #"mutation { kanban { add(input: {title: "fail-closed probe"}) { id } } }"#),
    Case(
      group: "sessions",
      mutation: #"mutation { sessions { trash(input: {id: "no-such-session"}) { __typename } } }"#),
    Case(
      group: "mcpServers",
      mutation:
        #"mutation { mcpServers { add(input: {id: "fail-closed-probe", url: "https://example.com/mcp", enabled: false}) { id } } }"#
    ),
    Case(
      group: "files",
      mutation: #"mutation { files { add(input: {id: "fail-closed-probe.txt", content: "x"}) { __typename } } }"#),
    Case(
      group: "snapshots",
      mutation: #"mutation { snapshots { takeSnapshot(input: {sessionId: "no-such-session"}) { __typename } } }"#),
    Case(
      group: "marketplaces",
      mutation:
        #"mutation { marketplaces { add(input: {url: "https://example.com/fail-closed.git", enabled: false}) { id } } }"#
    ),
  ]

  /// The mutation of each control endpoint, by its endpoint name.
  private static let controlCases = [
    Case(
      group: SettingsGraph.endpointName,
      mutation: #"mutation { updateSetting(input: {keyPath: ["theme"], value: "dark", level: USER}) { level } }"#),
    Case(
      group: ModelsGraph.endpointName,
      mutation: #"mutation { removeProfile(input: {id: "no-such-profile"}) { __typename } }"#),
  ]

  /// The result of one case: the code of each error (or its message when it has no code), and
  /// whether the root field gave data.
  ///
  /// - Parameters:
  ///   - text: The response.
  ///   - group: The group, the name of the root field of a `sah` mutation.
  /// - Returns: The result, as one line.
  private static func result(of text: String, group: String) throws -> String {
    let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    let errors = (object["errors"] as? [[String: Any]]) ?? []
    let codes = errors.map { error in
      ((error["extensions"] as? [String: Any])?["code"] as? String)
        ?? "no code: \(error["message"] as? String ?? "")"
    }
    let data = object["data"] as? [String: Any]
    let applied = data.map { root in
      if let field = root[group] as? [String: Any] {
        return field.values.contains { !($0 is NSNull) }
      }
      return root.values.contains { !($0 is NSNull) }
    } ?? false
    return codes.isEmpty ? (applied ? "applied" : "no data, no error") : "\(codes) applied=\(applied)"
  }

  /// Runs each case with no `ToolContext` and no viewer, and records the table.
  @Test func eachMutationWithNoToolContextAndNoViewerIsMeasured() async throws {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "GateFailsClosedTests")
    await composed.agent.registerSessionToolFactories([KanbanOperationTool.sessionToolFactory])
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "GateFailsClosedTests-cwd"))
    let surface = try #require(await composed.agent.sessions[session.sessionId]?.surface)
    let runCode = try #require(surface.tools.lazy.compactMap { $0 as? MultiTool }.first)
    let endpoint = try ComposedGraphQLEndpoint(groups: runCode.currentRegistry.graphQLGroups)
    var rows: [String] = []
    for item in Self.groupCases {
      let text = try await endpoint.execute(
        query: item.mutation, variables: [:], operationName: nil, viewer: nil)
      rows.append("\(item.group) | \(item.mutation) | \(try Self.result(of: text, group: item.group))")
    }
    for item in Self.controlCases {
      let control = try #require(surface.graphQLEndpoints.first { $0.name == item.group })
      let text = try await control.execute(
        query: item.mutation, variables: [:], operationName: nil, viewer: nil)
      rows.append("\(item.group) | \(item.mutation) | \(try Self.result(of: text, group: item.group))")
    }
    await session.harness.close()

    print("FAIL-CLOSED-TABLE\n" + rows.joined(separator: "\n"))
    #expect(rows.count == Self.groupCases.count + Self.controlCases.count)
  }
}

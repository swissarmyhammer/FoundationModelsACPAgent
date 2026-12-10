import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// `SettingsTool` (ACPA-17, D75): the model tool over the same engine as the
/// `settings` endpoint. It gives the endpoint through `GraphQLEndpointTool`,
/// and one operation through `OperationDescribing` for Multitool.
@Suite struct SettingsToolTests {
  /// The value of `compaction.trigger` that the user level sets.
  private static let userTrigger = 0.7

  /// The value of `compaction.trigger` that a session level sets.
  private static let sessionTrigger = 0.9

  /// The noun that a host gives to the tool in Multitool.
  private static let noun = "settings"

  /// An operation that the tool does not have.
  private static let unknownOperation = "drop settings"

  /// A tool over the one endpoint of `fixture`.
  ///
  /// - Parameter fixture: The fixture that holds the store and its endpoint.
  /// - Returns: The tool.
  private static func tool(over fixture: SettingsGraphFixture) -> SettingsTool {
    SettingsTool(endpoint: fixture.graph, fieldChecks: [])
  }

  /// A model's call of the settings tool: the call runs in a model run (``TestModelRun``), as
  /// each tool call of a session does. The gate of the endpoint refuses a change with no viewer
  /// and no `ToolContext` (`UNKNOWN_CALLER`).
  ///
  /// - Parameters:
  ///   - tool: The tool.
  ///   - arguments: The arguments of the call.
  /// - Returns: The answer of the tool.
  /// - Throws: What the tool throws.
  private static func modelCall(_ tool: SettingsTool, _ arguments: GraphQLArguments) async throws
    -> String
  {
    try await TestModelRun.run(tool: noun, op: SettingsTool.queryOperation) {
      try await tool.call(arguments: arguments)
    }
  }

  /// The arguments of an `updateSetting` call.
  ///
  /// - Parameters:
  ///   - value: The new value.
  ///   - level: The `SettingLevel` name.
  ///   - workingDirectory: The working directory of the session.
  /// - Returns: The arguments.
  private static func setArguments(_ value: Double, level: String, cwd workingDirectory: URL)
    -> GraphQLArguments
  {
    var variables = SettingsGraphFixture.variables(
      keyPath: SettingsGraphFixture.triggerKeyPath, cwd: workingDirectory)
    variables["value"] = .number(Number(value))
    variables["level"] = .string(level)
    return GraphQLArguments(query: SettingsGraphFixture.setMutation, variables: variables)
  }

  /// The tool gives one endpoint: the `settings` endpoint.
  @Test func theToolGivesTheSettingsEndpoint() throws {
    let fixture = try SettingsGraphFixture(label: "tool-endpoint")

    let endpoints = Self.tool(over: fixture).graphQLEndpoints

    #expect(endpoints.map(\.name) == [SettingsGraph.endpointName])
    #expect(endpoints.first?.scope == .server)
  }

  /// An `updateSetting` on each level and a `clearSetting` on the session level
  /// work through the tool, and the store has each change.
  @Test func eachLevelChangesThroughTheTool() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-levels")
    let tool = Self.tool(over: fixture)

    let user = try GraphQLReply(
      await Self.modelCall(tool, Self.setArguments(
          Self.userTrigger, level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)))
    let sessionSet = try GraphQLReply(
      await Self.modelCall(tool, Self.setArguments(
          Self.sessionTrigger, level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory
        )))
    let sessionValue = try await fixture.store.value(
      at: SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)
    var clearVariables = SettingsGraphFixture.variables(
      keyPath: SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)
    clearVariables["level"] = .string(SettingsGraphFixture.sessionLevel)
    let clear = try GraphQLReply(
      await Self.modelCall(tool, GraphQLArguments(
          query: SettingsGraphFixture.clearMutation, variables: clearVariables)))

    #expect(user.codes.isEmpty)
    #expect(sessionSet.codes.isEmpty)
    #expect(clear.codes.isEmpty)
    #expect(sessionValue == SettingsValue(value: .double(Self.sessionTrigger), level: .project))
    let restored = try await fixture.store.value(
      at: SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)
    #expect(restored == SettingsValue(value: .double(Self.userTrigger), level: .user))
    #expect(
      try clear.object(SettingsGraphFixture.clearField)["level"] as? String
        == SettingsGraphFixture.userLevel)
  }

  /// A field check that denies each mutation field, as a deny rule of the
  /// user does, and lets each read through.
  private struct DenyEachChange: GraphQLFieldCheck {
    /// The code of the denial.
    static let code = "RULE_DENIED"

    func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
      work.operations.allSatisfy(\.isReadOnly)
        ? nil : GraphQLFieldDenial(code: Self.code, message: "Denied by a rule of the test.")
    }
  }

  /// The tool runs the field checks of its session before the endpoint
  /// (card ^jf5nj5y): a change that a check denies gets the denial, and
  /// the store does not change. A model's `tools.settings.query` is thus
  /// checked by the rules as the change it is, not as the read that the
  /// one operation `query settings` names.
  @Test func aChangeThatACheckDeniesDoesNotRun() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-check-denies")
    let tool = SettingsTool(
      endpoint: fixture.graph, sessionDirectory: fixture.firstDirectory,
      fieldChecks: [DenyEachChange()])

    let reply = try GraphQLReply(
      await Self.modelCall(tool, Self.setArguments(
          Self.sessionTrigger, level: SettingsGraphFixture.sessionLevel,
          cwd: fixture.firstDirectory)))

    #expect(reply.codes == [DenyEachChange.code], "\(reply.text)")
    let session = try await fixture.store.value(
      at: SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)
    #expect(session?.level != .project)
  }

  /// A read passes the same checks and runs.
  @Test func aReadPassesTheChecksAndRuns() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-check-read")
    try await fixture.store.set(
      .double(Self.userTrigger), at: SettingsGraphFixture.triggerKeyPath, level: .user,
      byChildRun: false)
    let tool = SettingsTool(
      endpoint: fixture.graph, sessionDirectory: fixture.firstDirectory,
      fieldChecks: [DenyEachChange()])

    let reply = try GraphQLReply(
      await Self.modelCall(tool, GraphQLArguments(
          query: SettingsGraphFixture.sessionSettingQuery,
          variables: ["id": .string(SettingsGraphFixture.triggerKeyPath.joined(separator: "."))])))

    #expect(reply.codes.isEmpty, "\(reply.text)")
    #expect(try reply.object("setting")["value"] as? Double == Self.userTrigger)
  }

  /// The tool does not run a subscription.
  @Test func theToolRefusesASubscription() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-subscription")

    let reply = try GraphQLReply(
      await Self.modelCall(Self.tool(over: fixture), GraphQLArguments(
          query: SettingsGraphFixture.changesSubscription,
          variables: ["cwd": .string(fixture.firstDirectory.path)])))

    #expect(reply.codes == [GraphQLToolkitError.subscriptionNotInTool(hint: nil).code])
  }

  /// The tool describes one operation, `query settings`, whose parameters
  /// are the parts of a GraphQL call.
  @Test func theToolDescribesOneOperation() throws {
    let fixture = try SettingsGraphFixture(label: "tool-descriptors")

    let descriptors = Self.tool(over: fixture).operationDescriptors

    #expect(descriptors.map(\.opString) == [SettingsTool.queryOperation])
    #expect(descriptors.first?.parameters.map(\.name) == ["query", "variables", "operationName"])
    #expect(descriptors.first?.parameters.first?.required == true)
  }

  /// `perform(_:)` runs the document of an `op` payload over the same
  /// engine.
  @Test func performRunsTheDocument() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-perform")
    try await fixture.store.set(
      .double(Self.userTrigger), at: SettingsGraphFixture.triggerKeyPath, level: .user,
      byChildRun: false)
    let payload = GeneratedContent(
      properties: [
        "op": SettingsTool.queryOperation,
        "query":
          "{ setting(id: \"compaction.trigger\", cwd: \"\(fixture.firstDirectory.path)\") { value level } }",
      ])

    let reply = try GraphQLReply(await Self.tool(over: fixture).perform(payload))

    let setting = try reply.object("setting")
    #expect(setting["value"] as? Double == Self.userTrigger)
    #expect(setting["level"] as? String == SettingsGraphFixture.userLevel)
  }

  /// `perform(_:)` throws for an operation that the tool does not have.
  @Test func performRefusesAnUnknownOperation() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-unknown")
    let payload = GeneratedContent(properties: [
      "op": Self.unknownOperation, "query": "{ sections }",
    ])

    await #expect(throws: SettingsToolError.unknownOperation(Self.unknownOperation)) {
      try await Self.tool(over: fixture).perform(payload)
    }
  }

  // MARK: - The session folder

  /// A tool of the session whose folder is the first directory of
  /// `fixture`.
  ///
  /// - Parameter fixture: The fixture that holds the store and its endpoint.
  /// - Returns: The tool.
  private static func sessionTool(over fixture: SettingsGraphFixture) -> SettingsTool {
    SettingsTool(endpoint: fixture.graph, sessionDirectory: fixture.firstDirectory, fieldChecks: [])
  }

  /// The arguments of an `updateSetting` call on the session level with no `cwd`.
  ///
  /// - Parameter value: The new value.
  /// - Returns: The arguments.
  private static func sessionSetArguments(_ value: Double) -> GraphQLArguments {
    GraphQLArguments(
      query: SettingsGraphFixture.sessionSetMutation,
      variables: [
        "id": .string(SettingsGraphFixture.triggerKeyPath.joined(separator: ".")),
        "value": .number(Number(value)),
        "level": .string(SettingsGraphFixture.sessionLevel),
      ])
  }

  /// A query with no `cwd` gives the merged value for the session folder of
  /// the tool.
  @Test func aSessionToolReadsTheSettingOfItsSessionFolder() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-session-read")
    try await fixture.store.set(
      .double(Self.userTrigger), at: SettingsGraphFixture.triggerKeyPath, level: .user,
      byChildRun: false)
    try await fixture.store.set(
      .double(Self.sessionTrigger), at: SettingsGraphFixture.triggerKeyPath,
      level: .session(fixture.firstDirectory), byChildRun: false)

    let reply = try GraphQLReply(
      await Self.modelCall(Self.sessionTool(over: fixture), GraphQLArguments(
          query: SettingsGraphFixture.sessionSettingQuery,
          variables: ["id": .string(SettingsGraphFixture.triggerKeyPath.joined(separator: "."))])))

    let setting = try reply.object("setting")
    #expect(setting["value"] as? Double == Self.sessionTrigger)
    #expect(setting["level"] as? String == SettingsGraphFixture.sessionLevel)
  }

  /// The tool of a session shows no literal secret: a read of the whole
  /// `tools` and `cluster` sections, of a user file with a literal API key,
  /// a literal MCP header and a literal cluster password, gives each one as
  /// the redacted form. The tool calls the endpoint with no viewer, thus a
  /// model in a session of an external client reads the same redacted values.
  @Test(arguments: ClusterSecretCase.all)
  func aSessionToolShowsNoLiteralSecret(secret: ClusterSecretCase) async throws {
    let fixture = try SettingsGraphFixture(label: "tool-secret-\(secret.key)")
    let literal = "literal-secret-of-the-file-41b7"
    let tools = """
      tools:
        web:
          apiKeys:
            tavily: \(literal)
        mcp:
          - name: remote
            url: https://example.com/mcp
            headers:
              Authorization: \(literal)

      """
    try ConfigFileFixture.write(tools + secret.yaml(literal: literal), in: try fixture.userRoot)

    for section in ["tools", "cluster"] {
      let reply = try GraphQLReply(
        await Self.modelCall(Self.sessionTool(over: fixture), GraphQLArguments(
            query: SettingsGraphFixture.sessionSettingQuery,
            variables: ["id": .string(section)])))

      #expect(reply.codes.isEmpty, "\(section): \(reply.text)")
      #expect(!reply.text.contains(literal), "\(section)")
      #expect(reply.text.contains(ConfiguredSecret.redactedForm), "\(section)")
    }
  }

  /// An `updateSetting` on the session level with no `cwd` writes the level of the
  /// session folder of the tool, and no other folder.
  @Test func aSessionToolWritesTheSessionLevelOfItsSessionFolder() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-session-write")

    let reply = try GraphQLReply(
      await Self.modelCall(Self.sessionTool(over: fixture), Self.sessionSetArguments(Self.sessionTrigger)))

    #expect(reply.codes.isEmpty)
    let session = try await fixture.store.value(
      at: SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)
    #expect(session == SettingsValue(value: .double(Self.sessionTrigger), level: .project))
    let other = try await fixture.store.value(
      at: SettingsGraphFixture.triggerKeyPath, cwd: fixture.secondDirectory)
    #expect(other?.level != .project)
  }

  /// A session tool refuses a `cwd` that is not its session folder, and
  /// the level of that folder does not change.
  @Test func aSessionToolRefusesTheFolderOfAnOtherSession() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-session-other")

    let reply = try GraphQLReply(
      await Self.modelCall(Self.sessionTool(over: fixture), Self.setArguments(
          Self.sessionTrigger, level: SettingsGraphFixture.sessionLevel,
          cwd: fixture.secondDirectory)))

    #expect(reply.codes == [SettingsGraphError.otherSessionWorkingDirectory(path: "").code])
    let other = try await fixture.store.value(
      at: SettingsGraphFixture.triggerKeyPath, cwd: fixture.secondDirectory)
    #expect(other?.level != .project)
  }

  /// A session tool takes a `cwd` that names its own session folder.
  @Test func aSessionToolTakesItsOwnSessionFolder() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-session-own")

    let reply = try GraphQLReply(
      await Self.modelCall(Self.sessionTool(over: fixture), Self.setArguments(
          Self.sessionTrigger, level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory
        )))

    #expect(reply.codes.isEmpty)
    let session = try await fixture.store.value(
      at: SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)
    #expect(session == SettingsValue(value: .double(Self.sessionTrigger), level: .project))
  }

  /// Two tools over one store share one cursor sequence: a change through
  /// one tool moves the cursor that the other tool gives, and the endpoint
  /// of the first tool gives that change after the cursor that it gave
  /// before the change.
  @Test func twoToolsOnOneStoreShareOneCursorSequence() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-shared-cursor")
    let first = Self.tool(over: fixture)
    let second = Self.tool(over: fixture)
    let cursorQuery = GraphQLArguments(query: SettingsGraphFixture.cursorQuery)
    let before = try #require(
      try GraphQLReply(await Self.modelCall(first, cursorQuery)).data?[
        SettingsGraphFixture.cursorField]
        as? String)

    // The write is a model's tool call, and the test requires that it changed the setting before
    // it reads the change: a refused write gives no change, and the read would wait for ever.
    let write = try GraphQLReply(
      await Self.modelCall(second, Self.setArguments(
          Self.userTrigger, level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)))
    try #require(write.codes.isEmpty, "\(write.text)")

    let firstAfter = try GraphQLReply(await Self.modelCall(first, cursorQuery)).data?[
      SettingsGraphFixture.cursorField]
    let secondAfter = try GraphQLReply(await Self.modelCall(second, cursorQuery)).data?[
      SettingsGraphFixture.cursorField]
    let after = try #require(firstAfter as? String)
    #expect(after != before)
    #expect(secondAfter as? String == after)
    let endpoint = try #require(first.graphQLEndpoints.first)
    var changes = try await endpoint.subscribe(
      query: SettingsGraphFixture.changesSubscription, variables: ["after": .string(before)],
      operationName: nil,
      viewer: nil
    ).makeAsyncIterator()
    let change = try GraphQLReply(try #require(try await changes.next())).object("changes")
    #expect(change["cursor"] as? String == after)
    #expect(change["keyPath"] as? [String] == SettingsGraphFixture.triggerKeyPath)
  }

  /// Multitool mounts the tool under a noun that the host gives.
  @Test func multitoolMountsTheTool() throws {
    let fixture = try SettingsGraphFixture(label: "tool-multitool")

    #expect(throws: Never.self) {
      try MultiTool.Builder(mode: .open).withOperationTool(
        noun: Self.noun, tool: Self.tool(over: fixture)
      )
      .buildRegistry()
    }
  }
}

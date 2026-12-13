import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// A model run calls the `settings` endpoint (ACPA-17, D75): the call has no viewer and reads
/// and writes through the same engine as a client. The model reaches the endpoint with the group
/// `settings` of the `graphql` tool; the tests call the endpoint in the context of a model run
/// (``ModelRun``).
@Suite struct SettingsModelCallTests {
  /// The value of `compaction.trigger` that the user level sets.
  private static let userTrigger = 0.7

  /// The value of `compaction.trigger` that a session level sets.
  private static let sessionTrigger = 0.9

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

  /// An `updateSetting` on each level and a `clearSetting` on the session level
  /// work through a model call, and the store has each change.
  @Test func eachLevelChangesThroughAModelCall() async throws {
    let fixture = try SettingsGraphFixture(label: "tool-levels")
    let tool = fixture.graph

    let user = try GraphQLReply(
      await tool.callAsModel(
        arguments: Self.setArguments(
          Self.userTrigger, level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)))
    let sessionSet = try GraphQLReply(
      await tool.callAsModel(
        arguments: Self.setArguments(
          Self.sessionTrigger, level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory
        )))
    let sessionValue = try await fixture.store.value(
      at: SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)
    var clearVariables = SettingsGraphFixture.variables(
      keyPath: SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)
    clearVariables["level"] = .string(SettingsGraphFixture.sessionLevel)
    let clear = try GraphQLReply(
      await tool.callAsModel(
        arguments: GraphQLArguments(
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

  /// A model call shows no literal secret: a read of the whole
  /// `tools` and `cluster` sections, of a user file with a literal API key,
  /// a literal MCP header and a literal cluster password, gives each one as
  /// the redacted form. A model call has no viewer, thus a
  /// model in a session of an external client reads the same redacted values.
  @Test(arguments: ClusterSecretCase.all)
  func aModelCallShowsNoLiteralSecret(secret: ClusterSecretCase) async throws {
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
        await fixture.graph.callAsModel(
          arguments: GraphQLArguments(
            query: SettingsGraphFixture.sessionSettingQuery,
            variables: ["id": .string(section)])))

      #expect(reply.codes.isEmpty, "\(section): \(reply.text)")
      #expect(!reply.text.contains(literal), "\(section)")
      #expect(reply.text.contains(ConfiguredSecret.redactedForm), "\(section)")
    }
  }

  /// A change through a model call moves the cursor, and the endpoint gives that change after the
  /// cursor that it gave before the change.
  @Test func aChangeMovesTheCursorAndTheSubscriptionGivesIt() async throws {
    let fixture = try SettingsGraphFixture(label: "model-cursor")
    let cursorQuery = GraphQLArguments(query: SettingsGraphFixture.cursorQuery)
    let before = try #require(
      try GraphQLReply(await fixture.graph.callAsModel(arguments: cursorQuery)).data?[
        SettingsGraphFixture.cursorField]
        as? String)

    // The test requires that the write changed the setting before it reads the change: a refused
    // write gives no change, and the read would wait for ever.
    let write = try GraphQLReply(
      await fixture.graph.callAsModel(
        arguments: Self.setArguments(
          Self.userTrigger, level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)))
    try #require(write.codes.isEmpty, "\(write.text)")

    let afterReply = try GraphQLReply(await fixture.graph.callAsModel(arguments: cursorQuery)).data?[
      SettingsGraphFixture.cursorField]
    let after = try #require(afterReply as? String)
    #expect(after != before)
    var changes = try await fixture.graph.subscribe(
      query: SettingsGraphFixture.changesSubscription, variables: ["after": .string(before)],
      operationName: nil,
      viewer: nil
    ).makeAsyncIterator()
    let change = try GraphQLReply(
      try #require(try await changes.nextWithDeadline("the next element of changes"))
    ).object("changes")
    #expect(change["cursor"] as? String == after)
    #expect(change["keyPath"] as? [String] == SettingsGraphFixture.triggerKeyPath)
  }
}

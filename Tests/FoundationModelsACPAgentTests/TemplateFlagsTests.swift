import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsSkills
import Testing

@testable import FoundationModelsACPAgent

/// The template flags of a skill (card ^v49kqhc, accepted 2026-12-08): `tools.<noun>.enabled` is
/// true when the noun tool is in the list of the model, and `graphql.<group>.enabled` is true
/// when the group is in the one schema of the session. The doors `searchTools`, `runCode` and
/// `graphql` have no flag, and `tools.kanban.enabled` is gone.
@Suite struct TemplateFlagsTests {
  /// The key of the flags of the GraphQL groups.
  private static let graphQLKey = "graphql"

  /// The key of the flags of the noun tools.
  private static let toolsKey = "tools"

  /// The key of the value of one flag.
  private static let enabledKey = "enabled"

  /// The flags of the in-code configuration, in a mode.
  ///
  /// - Parameters:
  ///   - mode: The tool mode.
  ///   - tools: The tool groups, or `nil` for the defaults.
  /// - Returns: The template values.
  private static func values(
    mode: ToolMode = .open, tools: ToolsConfiguration = AgentConfiguration.withoutMarketplaces.tools
  ) -> [String: TemplateValue] {
    ToolCatalog.skillsTemplateContext(tools, mode: mode, userPresence: .interactive)
  }

  /// The value of one flag.
  ///
  /// - Parameters:
  ///   - family: `tools` or `graphql`.
  ///   - name: The name of the noun or of the group.
  ///   - values: The template values.
  /// - Returns: The flag, or `nil` when the values have no such flag.
  private static func flag(
    _ family: String, _ name: String, in values: [String: TemplateValue]
  ) -> Bool? {
    guard case .dictionary(let entries)? = values[family], case .dictionary(let entry)? = entries[name],
      case .bool(let isOn)? = entry[enabledKey]
    else {
      return nil
    }
    return isOn
  }

  /// The group `kanban` is in the schema of each session.
  @Test func theKanbanGroupIsInTheSchema() {
    #expect(Self.flag(Self.graphQLKey, "kanban", in: Self.values()) == true)
  }

  /// `tools.kanban.enabled` is gone: the kanban board is a group and no noun tool.
  @Test func theKanbanNounHasNoFlag() {
    #expect(Self.flag(Self.toolsKey, "kanban", in: Self.values()) == nil)
  }

  /// The group `git` is a group of the schema, and it has no noun flag.
  @Test func theGitGroupIsInTheSchemaAndHasNoNounFlag() {
    let values = Self.values()

    #expect(
      [Self.flag(Self.graphQLKey, "git", in: values), Self.flag(Self.toolsKey, "git", in: values)]
        == [true, nil])
  }

  /// The group `environment` follows the configuration.
  @Test func theEnvironmentGroupFollowsTheConfiguration() {
    var tools = AgentConfiguration.withoutMarketplaces.tools
    tools.environment = .disabled

    #expect(Self.flag(Self.graphQLKey, "environment", in: Self.values(tools: tools)) == false)
  }

  /// The group `code` is not in the schema of a `sandboxed` session.
  @Test func theCodeGroupIsOutOfTheSchemaOfASandboxedSession() {
    #expect(Self.flag(Self.graphQLKey, "code", in: Self.values(mode: .sandboxed)) == false)
  }

  /// The noun tool of the code context has the key `code`, the name of its noun.
  @Test func theCodeNounHasTheFlagCode() {
    #expect(Self.flag(Self.toolsKey, "code", in: Self.values()) == true)
  }

  /// The tool `sessions` is a noun tool of each session.
  @Test func theSessionsNounIsOn() {
    #expect(Self.flag(Self.toolsKey, "sessions", in: Self.values()) == true)
  }

  /// The tool `snapshots` is a noun tool of each session.
  @Test func theSnapshotsNounIsOn() {
    #expect(Self.flag(Self.toolsKey, "snapshots", in: Self.values()) == true)
  }

  /// The doors have no flag.
  @Test func theDoorsHaveNoFlag() {
    let values = Self.values()

    #expect(
      ["searchTools", "runCode", "graphql"].allSatisfy { door in
        Self.flag(Self.toolsKey, door, in: values) == nil
          && Self.flag(Self.graphQLKey, door, in: values) == nil
      })
  }

  /// A session agent that keeps only `web` leaves each GraphQL group in the schema: the tools of
  /// an agent filter the list of the model, and not the schema (D90 (c)).
  @Test func anAgentFilterDoesNotChangeTheSchemaFlags() throws {
    let definition = try SessionAgentToolsTests.definition(keys: ["tools: [web]"])

    let values = ToolCatalog.skillsTemplateContext(
      AgentConfiguration.withoutMarketplaces.tools, mode: .open, userPresence: .interactive,
      sessionAgent: definition)

    #expect(
      [
        Self.flag(Self.graphQLKey, "kanban", in: values),
        Self.flag(Self.graphQLKey, "settings", in: values),
        Self.flag(Self.toolsKey, "shell", in: values),
      ] == [true, true, false])
  }

  /// The values of an agent run have the same two families.
  @Test func aRunGetsTheSchemaFlagsToo() throws {
    let closure = ToolCatalog.runTemplateContext(
      AgentConfiguration.withoutMarketplaces.tools, mode: .open, userPresence: .interactive)

    let values = closure(try SessionAgentToolsTests.definition(keys: []), [])

    #expect(Self.flag(Self.graphQLKey, "kanban", in: values) == true)
  }
}

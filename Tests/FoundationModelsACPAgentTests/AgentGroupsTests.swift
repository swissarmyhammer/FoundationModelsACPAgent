import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The two groups of the agent itself in the one endpoint `sah` (step 5, card ^4gj3a0j; the names
/// of the contract of 2026-12-10): `settings` over the `settings` endpoint, and `profiles` over
/// the `models` endpoint. Each field of a group delegates to a root field of its endpoint, so the
/// endpoints, their resolvers and their goldens do not change.
@Suite struct AgentGroupsTests {
  /// The fields of the group `settings`, by the root type, as the contract names them.
  private static let settingsFields = GraphQLCatalogGroup.Fields(
    query: [
      "show": "setting", "diagnostics": "problems", "sections": "sections",
      "reasoningEffort": "reasoningEffort", "cursor": "cursor",
    ],
    mutation: ["update": "updateSetting", "clear": "clearSetting", "setReasoningEffort": "setReasoningEffort"])

  /// The fields of the group `profiles`, by the root type, as the contract names them.
  private static let profilesFields = GraphQLCatalogGroup.Fields(
    query: [
      "list": "profiles", "show": "profile", "profileNotes": "profileNotes", "diagnostics": "diagnostics",
      "models": "models", "cursor": "cursor",
    ],
    mutation: ["add": "addProfile", "update": "updateProfile", "save": "saveProfile", "remove": "removeProfile"])

  /// Each field of a group: the standard fields and the other fields.
  ///
  /// - Parameter group: The group.
  /// - Returns: The fields, by the root type.
  private static func allFields(of group: GraphQLCatalogGroup) -> GraphQLCatalogGroup.Fields {
    GraphQLCatalogGroup.Fields(
      query: group.standardFields.query.merging(group.extraFields.query) { standard, _ in standard },
      mutation: group.standardFields.mutation.merging(group.extraFields.mutation) { standard, _ in standard })
  }

  /// The group `settings` has the fields of the contract.
  @Test func theSettingsGroupHasTheFieldsOfTheContract() throws {
    let fixture = try SettingsGraphFixture(label: "agent-groups-settings-fields")

    let group = fixture.graph.catalogGroup

    #expect(Self.allFields(of: group) == Self.settingsFields)
  }

  /// The group `settings` has the feed `settingsChanged` over the subscription `changes`.
  @Test func theSettingsGroupHasTheFeedSettingsChanged() throws {
    let fixture = try SettingsGraphFixture(label: "agent-groups-settings-feed")

    let group = fixture.graph.catalogGroup

    #expect(group.feeds == ["settingsChanged": "changes"])
  }

  /// The group `settings` passes the group check of Extras for a group that is no catalog.
  @Test func theSettingsGroupPassesTheGroupCheck() async throws {
    let fixture = try SettingsGraphFixture(label: "agent-groups-settings-check")

    let problems = await GraphQLCatalogGroupConformance.problems(graphGroup: fixture.graph.catalogGroup)

    #expect(problems.isEmpty, "\(problems)")
  }

  /// The group `profiles` has the fields of the contract.
  @Test func theProfilesGroupHasTheFieldsOfTheContract() throws {
    let catalog = try ModelsGraphProfileCatalogTests.Catalog("agent-groups-profiles-fields")

    let group = catalog.graph.catalogGroup

    #expect(Self.allFields(of: group) == Self.profilesFields)
  }

  /// The group `profiles` has the feed `profilesChanged` over the subscription `changes`.
  @Test func theProfilesGroupHasTheFeedProfilesChanged() throws {
    let catalog = try ModelsGraphProfileCatalogTests.Catalog("agent-groups-profiles-feed")

    let group = catalog.graph.catalogGroup

    #expect(group.feeds == ["profilesChanged": "changes"])
  }

  /// The group `profiles` and the `models` tool pass the catalog group check of Extras for the
  /// noun `profile`, with the column `diagnostics` and no Trash.
  @Test func theProfilesGroupPassesTheGroupCheck() async throws {
    let catalog = try ModelsGraphProfileCatalogTests.Catalog("agent-groups-profiles-check")
    let tool = try ModelsTool(endpoint: catalog.graph, sessionDirectory: catalog.fixture.firstDirectory)

    let problems = await GraphQLCatalogGroupConformance.problems(
      group: catalog.graph.catalogGroup, tool: tool.operationTool, noun: ModelsNouns.profile,
      columns: ModelsGraph.profileColumns)

    #expect(problems.isEmpty, "\(problems)")
  }

  /// The schema-only group `settings` is the same group as the live one (Extras'
  /// `GraphQLSchemaOnlyGroupCheck`), with no store.
  @Test func theSchemaOnlySettingsGroupIsTheLiveGroup() async throws {
    let fixture = try SettingsGraphFixture(label: "agent-groups-settings-schema-only")

    let problems = await GraphQLSchemaOnlyGroupCheck.problems(
      schemaOnly: try SettingsGraph.schemaOnlyGroup(), live: fixture.graph.catalogGroup,
      liveEndpointNameHints: fixture.graph.nameHints)

    #expect(problems.isEmpty, "\(problems)")
  }

  /// The schema-only group `profiles` is the same group as the live one (Extras'
  /// `GraphQLSchemaOnlyGroupCheck`), with no store.
  @Test func theSchemaOnlyProfilesGroupIsTheLiveGroup() async throws {
    let catalog = try ModelsGraphProfileCatalogTests.Catalog("agent-groups-profiles-schema-only")

    let problems = await GraphQLSchemaOnlyGroupCheck.problems(
      schemaOnly: try ModelsGraph.schemaOnlyGroup(), live: catalog.graph.catalogGroup,
      liveEndpointNameHints: catalog.graph.nameHints)

    #expect(problems.isEmpty, "\(problems)")
  }

  /// The old name `problems` of the group `settings` gets a correction that names `diagnostics`.
  @Test func theOldNameProblemsGetsACorrectionToDiagnostics() async throws {
    let fixture = try SettingsGraphFixture(label: "agent-groups-problems")
    let gate = ComposedGraphQLGate(checks: [], isChildRun: false, sessionGroups: nil, folderCheck: nil)
    let endpoint = try ComposedGraphQLEndpoint(groups: [fixture.graph.catalogGroup], gate: gate)

    let response = try await endpoint.execute(
      query: "{ settings { problems { items { message } } } }", variables: [:], operationName: nil,
      viewer: GraphQLViewer(clientId: "agent-groups-person"))

    #expect(response.contains("diagnostics"), "\(response)")
  }

  /// The two groups compose one schema with the types of each group.
  @Test func theTwoGroupsComposeOneSchema() throws {
    let fixture = try SettingsGraphFixture(label: "agent-groups-compose")
    let catalog = try ModelsGraphProfileCatalogTests.Catalog("agent-groups-compose")
    let gate = ComposedGraphQLGate(checks: [], isChildRun: false, sessionGroups: nil, folderCheck: nil)

    let endpoint = try ComposedGraphQLEndpoint(
      groups: [fixture.graph.catalogGroup, catalog.graph.catalogGroup], gate: gate)

    #expect(endpoint.wireGroups.map(\.name) == ["profiles", "settings"])
  }
}

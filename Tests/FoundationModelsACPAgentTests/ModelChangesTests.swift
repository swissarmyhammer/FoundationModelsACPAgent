import Foundation
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// What a model may change through the `settings` and the `models` endpoints (card `^kkq0vwz`):
/// `GraphQLCatalogGroupConformance.modelChanges(of:)` gives the same rows as the table of the
/// coordinator (/tmp/sah-shared/model-change-table.md, the rows of ACPAgent). The marks state the
/// behaviour of main before 2026-12-09 (/tmp/sah-shared/model-change-rule.md): a model and a child
/// run may change a setting; a model may change a profile, and a child run may not (D193).
@Suite struct ModelChangesTests {
  /// The report of a group over the schema and the marks of an endpoint.
  ///
  /// - Parameter endpoint: The endpoint.
  /// - Returns: The lines of `modelChanges(of:)`.
  private static func modelChanges(of endpoint: any GraphQLEndpoint) -> [String] {
    GraphQLCatalogGroupConformance.modelChanges(
      of: GraphQLCatalogGroup(
        name: endpoint.name, owner: "FoundationModelsACPAgent", scope: endpoint.scope,
        sdl: endpoint.schema, standardFields: GraphQLCatalogGroup.Fields(), feeds: [:],
        fieldMarks: endpoint.fieldMarks, endpoint: { _ in endpoint }))
  }

  /// A model and a child run may change each setting and the reasoning effort of their own
  /// session.
  @Test func theSettingsEndpointIsOpenToAModelAndAChildRun() throws {
    let fixture = try SettingsGraphFixture(label: "ModelChangesTests-settings")

    #expect(
      Self.modelChanges(of: fixture.graph) == [
        "A model may change Mutation.clearSetting in the group settings (clear setting); a child run can too.",
        "A model may change Mutation.setReasoningEffort in the group settings (set reasoning effort); "
          + "a child run can too.",
        "A model may change Mutation.updateSetting in the group settings (update setting); a child run can too.",
      ])
  }

  /// A model may change a profile; a child run may not.
  @Test func theModelsEndpointIsOpenToAModelAndClosedToAChildRun() throws {
    let fixture = try SettingsGraphFixture(label: "ModelChangesTests-models")

    #expect(
      Self.modelChanges(of: ModelsGraphTests.graph(fixture)) == [
        "A model may change Mutation.addProfile in the group models (add profile); a child run cannot.",
        "A model may change Mutation.removeProfile in the group models (remove profile); a child run cannot.",
        "A model may change Mutation.saveProfile in the group models (save profile); a child run cannot.",
        "A model may change Mutation.updateProfile in the group models (update profile); a child run cannot.",
      ])
  }
}

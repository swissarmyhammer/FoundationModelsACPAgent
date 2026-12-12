import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The groups of the one GraphQL endpoint `sah` of a working directory, for the `doctor` command
/// (card ^ae15rp3, Part C): the doctor builds them from the parts that need no model
/// (``CatalogGroupContext``), with no network and no MCP connect, and gives them to Multitool's
/// `ComposedGraphQLDoctor`. A group that needs a part of a running agent is not in the result,
/// and the doctor does not report it: no user can correct its absence, and `doctor` exits 0 on a
/// healthy folder.
@Suite struct GraphQLGroupsDoctorTests {
  /// The groups that the doctor builds for a working directory: the capability groups of the
  /// registry and the catalog groups that need no live agent.
  private static let builtGroups: Set<String> = [
    "files", "git", "environment", "marketplaces", "mcpServers", "skills", "rules", "agents",
  ]

  /// The context of the groups of a new working directory, with no part of an agent.
  ///
  /// - Parameter label: The label of the folders of the test.
  /// - Returns: The context.
  /// - Throws: The error of the settings folders.
  private static func context(label: String) throws -> CatalogGroupContext {
    var configuration = AgentConfiguration.withoutMarketplaces
    configuration.tools.codeContext = .disabled
    return CatalogGroupContext(
      workingDirectory: makeResolvedDirectory(label: "GraphQLGroupsDoctorTests-\(label)-cwd"),
      configuration: configuration,
      settingsFolders: try SettingsFoldersFixture.make(label: "GraphQLGroupsDoctorTests-\(label)"),
      mode: .open, agentConflictVersions: InertConflictVersionSource())
  }

  /// The doctor builds each group that needs no live agent.
  @Test func theDoctorBuildsEachGroupThatNeedsNoAgent() async throws {
    let groups = await ToolCatalog.doctorGroups(context: try Self.context(label: "built"))

    #expect(Set(groups.groups.map(\.name)) == Self.builtGroups)
  }

  /// A healthy folder has no left-out group: a group that needs a part of a running agent is
  /// not reported.
  @Test func aHealthyFolderHasNoLeftOutGroup() async throws {
    let groups = await ToolCatalog.doctorGroups(context: try Self.context(label: "left-out"))

    #expect(groups.leftOut.isEmpty, "\(groups.leftOut)")
  }

  /// The component gives one pass for each built group, and no warning and no error on a healthy
  /// folder: the groups compose one schema.
  @Test func theComponentGivesARowForEachGroup() async throws {
    let doctor = GraphQLGroupsDoctor(context: try Self.context(label: "rows"))

    let checks = await doctor.runHealthChecks()

    #expect(checks.filter { $0.status == .ok }.count == Self.builtGroups.count, "\(checks)")
    #expect(checks.allSatisfy { $0.status == .ok }, "\(checks)")
  }
}

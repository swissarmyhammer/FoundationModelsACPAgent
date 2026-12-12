import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The tags of an MCP server (card ^ka82wzy): the settings storage writes them with the server
/// and reads them again, so a tag edit survives a reload, and the tags of a server in the Trash
/// come back with a restore.
@Suite struct MCPServerTagStorageTests {
  /// The name of the server in each test.
  private static let name = "remote"

  /// The tags that the tests add.
  private static let tags = ["team", "work"]

  /// The settings of the test and a registry over their user level.
  private struct Fixture {
    /// The settings of the fixture.
    let settings: SettingsGraphFixture

    /// The secret store of the fixture.
    let secrets = InMemoryWritableSecretStore()

    /// Makes the settings and adds one http server with no tag.
    ///
    /// - Parameter label: The label of the folders.
    /// - Throws: The error of the add.
    init(_ label: String) async throws {
      settings = try SettingsGraphFixture(label: "mcp-tags-\(label)")
      _ = try await makeRegistry().add(
        MCPServerEntry(
          name: MCPServerTagStorageTests.name,
          transport: .http(url: "https://example.com/mcp", headers: [:])))
    }

    /// Makes a registry over a new storage of the same settings. A new registry reads the file
    /// again, as a restart of the agent does.
    ///
    /// - Returns: The registry.
    func makeRegistry() -> MCPServerRegistry {
      MCPServerRegistry(
        storage: SettingsMCPServerStorage(store: settings.store, secrets: secrets),
        reservedNames: [], secrets: AgentMCPServerSecrets(writer: secrets))
    }

    /// The tags of the server, read through a new registry.
    ///
    /// - Returns: The tags.
    /// - Throws: The error of the read.
    func reloadedTags() async throws -> [String] {
      try await makeRegistry().server(named: MCPServerTagStorageTests.name)?.tags ?? []
    }
  }

  /// A tag edit is still there after a reload.
  @Test func aTagEditSurvivesAReload() async throws {
    let fixture = try await Fixture("reload")

    _ = try await fixture.makeRegistry().tag(Self.tags, named: Self.name)

    #expect(try await fixture.reloadedTags() == Self.tags)
  }

  /// An untag is still there after a reload.
  @Test func anUntagSurvivesAReload() async throws {
    let fixture = try await Fixture("untag")
    _ = try await fixture.makeRegistry().tag(Self.tags, named: Self.name)

    _ = try await fixture.makeRegistry().untag([Self.tags[0]], named: Self.name)

    #expect(try await fixture.reloadedTags() == [Self.tags[1]])
  }

  /// A server in the Trash keeps its tags, and a restore gives them back.
  @Test func aRestoreGivesBackTheTagsOfTheTrash() async throws {
    let fixture = try await Fixture("restore")
    _ = try await fixture.makeRegistry().tag(Self.tags, named: Self.name)
    _ = try await fixture.makeRegistry().trash(named: Self.name, at: Date(timeIntervalSince1970: 0))

    _ = try await fixture.makeRegistry().restore(named: Self.name)

    #expect(try await fixture.reloadedTags() == Self.tags)
  }
}

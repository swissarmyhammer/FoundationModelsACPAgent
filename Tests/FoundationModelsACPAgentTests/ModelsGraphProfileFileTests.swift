import Foundation
import FoundationModelsExtras
import FoundationModelsRouter
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The profile files on the `models` endpoint: `Query.profiles` names the
/// layer of each profile, and `saveProfile` and `removeProfile` change the
/// files through the profile store. A child agent
/// run cannot change them (D193), and an external client cannot change them.
@Suite struct ModelsGraphProfileFileTests {
  /// The text of a `saveProfile` mutation of a user profile `custom`.
  private static let saveUserDocument = """
    mutation { saveProfile(name: "custom", profile: {standard: ["mlx-community/Qwen3-4B-4bit"]}, \
    layer: USER) { name layer { name } } }
    """

  /// The text of a `removeProfile` mutation of the user profile `custom`.
  private static let removeUserDocument = """
    mutation { removeProfile(input: {id: "custom", layer: USER}) { id layer { name } } }
    """

  /// `true` when `reply` gives the removed user profile `custom`: the
  /// standard result of `remove` is the profile that it removed.
  ///
  /// - Parameter reply: The reply of ``removeUserDocument``.
  /// - Returns: `true` for the id `custom` in the layer `USER`.
  private static func removedTheUserProfile(_ reply: GraphQLReply) -> Bool {
    guard let removed = reply.data?["removeProfile"] as? [String: Any] else {
      return false
    }
    return removed["id"] as? String == "custom"
      && ModelsGraphProfileCatalogTests.layerName(removed) == "USER"
  }

  /// An endpoint over a settings fixture, whose calls run in a child agent
  /// run or not.
  ///
  /// - Parameters:
  ///   - fixture: The settings fixture.
  ///   - isChildRun: Whether each call runs in a child agent run.
  /// - Returns: The endpoint.
  private static func graph(_ fixture: SettingsGraphFixture, isChildRun: Bool = false) -> ModelsGraph {
    ModelsGraph(
      store: fixture.store, storage: ModelsGraphTests.builtinStorage(),
      profiles: ProfileStore(settingsFolders: fixture.store.settingsFolders),
      isChildRun: { isChildRun })
  }

  /// A viewer with a given trust.
  ///
  /// - Parameter trust: The trust of the client.
  /// - Returns: The viewer.
  private static func viewer(_ trust: GraphQLViewer.Trust) -> GraphQLViewer {
    GraphQLViewer(clientId: "client-\(trust.rawValue)", trust: trust)
  }

  /// The profile files of the fixture.
  ///
  /// - Parameter fixture: The settings fixture.
  /// - Returns: The layers.
  private static func layers(_ fixture: SettingsGraphFixture) -> ProfileLayers {
    ProfileLayers(settingsFolders: fixture.store.settingsFolders)
  }

  /// The layer of each profile row, by name.
  ///
  /// - Parameter graph: The endpoint.
  /// - Returns: The layers.
  private static func rowLayers(_ graph: ModelsGraph) async throws -> [String: String] {
    let reply = try await ModelsGraphTests.run(graph, "{ profiles { items { name layer { name } } } }")
    let rows = try #require(
      (reply.data?["profiles"] as? [String: Any])?["items"] as? [[String: Any]], "\(reply.text)")
    return Dictionary(
      uniqueKeysWithValues: rows.compactMap { row in
        let layer = row["layer"] as? [String: Any]
        return (row["name"] as? String).map { ($0, layer?["name"] as? String ?? "") }
      })
  }

  /// The text of a profile file that needs a higher agent version than
  /// this agent: its `standard` model and its `requires` line.
  private static let futureRequires =
    "standard:\n  - mlx-community/Qwen3-4B-4bit\nrequires: \"99.0.0\"\n"

  /// A settings fixture whose user layer has the profile file `future`,
  /// which needs a higher agent version than this agent.
  ///
  /// - Parameter label: The label of the fixture folders.
  /// - Returns: The fixture.
  private static func futureProfileFixture(label: String) throws -> SettingsGraphFixture {
    let fixture = try SettingsGraphFixture(label: label)
    try writeProfileFile(named: "future", contents: futureRequires, in: fixture.userRoot)
    return fixture
  }

  /// A settings fixture whose user layer has the profile `custom`, which
  /// ``saveUserDocument`` saved through the endpoint.
  ///
  /// - Parameter label: The label of the fixture folders.
  /// - Returns: The fixture.
  private static func savedProfileFixture(label: String) async throws -> SettingsGraphFixture {
    let fixture = try SettingsGraphFixture(label: label)
    let reply = try await ModelsGraphTests.run(graph(fixture), saveUserDocument)
    try #require(reply.codes.isEmpty, "\(reply.text)")
    return fixture
  }

  // MARK: - Query.profiles

  /// Each default profile of the marketplace has the layer MARKETPLACE.
  @Test func eachMarketplaceProfileHasTheMarketplaceLayer() async throws {
    let fixture = try SettingsGraphFixture(
      label: "models-files-marketplace", secretStore: InMemorySecretStore(), profiles: .marketplace)

    let layers = try await Self.rowLayers(Self.graph(fixture))

    #expect(layers == ["large": "MARKETPLACE", "medium": "MARKETPLACE", "small": "MARKETPLACE"])
  }

  /// A profile file that needs a higher agent version gives a note with
  /// its name, and no row.
  @Test func aProfileThatNeedsAHigherAgentGivesANote() async throws {
    let fixture = try Self.futureProfileFixture(label: "models-files-note")

    let reply = try await ModelsGraphTests.run(
      Self.graph(fixture), "{ profileNotes { name requires text } }")

    let notes = try #require(reply.data?["profileNotes"] as? [[String: Any]], "\(reply.text)")
    #expect(notes.map { $0["name"] as? String } == ["future"])
  }

  /// A profile file that needs a higher agent version is not a row.
  @Test func aProfileThatNeedsAHigherAgentIsNotARow() async throws {
    let fixture = try Self.futureProfileFixture(label: "models-files-note-row")

    #expect(try await Self.rowLayers(Self.graph(fixture))["future"] == nil)
  }

  // MARK: - saveProfile

  /// A save writes the user file, and the profile has the layer USER.
  @Test func aSaveWritesTheUserProfile() async throws {
    let fixture = try SettingsGraphFixture(label: "models-files-save")
    let graph = Self.graph(fixture)

    let reply = try await ModelsGraphTests.run(graph, Self.saveUserDocument)

    #expect(reply.codes.isEmpty, "\(reply.text)")
    #expect(try Self.layers(fixture).read("custom", cwd: nil).standard == ["mlx-community/Qwen3-4B-4bit"])
    #expect(try await Self.rowLayers(graph)["custom"] == "USER")
  }

  /// A profile file of the user has no target memory.
  @Test func aUserProfileHasNoTargetMemory() async throws {
    let fixture = try await Self.savedProfileFixture(label: "models-files-target-memory")

    let rows = try await ModelsGraphTests.windowRows(Self.graph(fixture))

    #expect(rows["custom"]?["targetMemory"] is NSNull)
  }

  /// A save of a profile with an unknown key is refused, and writes no
  /// file.
  @Test func aSaveOfAnUnknownKeyIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "models-files-unknown")

    let reply = try await ModelsGraphTests.run(
      Self.graph(fixture),
      #"mutation { saveProfile(name: "custom", profile: {slots: []}, layer: USER) { name } }"#)

    #expect(reply.codes == ["INVALID_PROFILE"])
    #expect(!Self.layers(fixture).names(cwd: nil).contains("custom"))
  }

  /// A save to the marketplace layer is refused: the marketplace profiles
  /// are read-only.
  @Test func aSaveToTheMarketplaceLayerIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "models-files-marketplace-save")

    let reply = try await ModelsGraphTests.run(
      Self.graph(fixture),
      #"mutation { saveProfile(name: "large", profile: {}, layer: MARKETPLACE) { name } }"#)

    #expect(reply.codes == ["PROFILE_READ_ONLY"])
  }

  /// A save to the project layer with no working directory is refused.
  @Test func aProjectSaveWithNoWorkingDirectoryIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "models-files-no-cwd")

    let reply = try await ModelsGraphTests.run(
      Self.graph(fixture),
      #"mutation { saveProfile(name: "custom", profile: {}, layer: PROJECT) { name } }"#)

    #expect(reply.codes == ["MISSING_CWD"])
  }

  /// A save in a child agent run is refused, and writes no file.
  @Test func aChildRunCannotSaveAProfile() async throws {
    let fixture = try SettingsGraphFixture(label: "models-files-child-save")

    let reply = try await ModelsGraphTests.run(
      Self.graph(fixture, isChildRun: true), Self.saveUserDocument)

    #expect(reply.codes == [ChildAgentRun.refusalCode])
    #expect(!Self.layers(fixture).names(cwd: nil).contains("custom"))
  }

  /// A save of an external client is refused, and writes no file.
  @Test func anExternalClientCannotSaveAProfile() async throws {
    let fixture = try SettingsGraphFixture(label: "models-files-external-save")

    let reply = try await ModelsGraphTests.run(
      Self.graph(fixture), Self.saveUserDocument, viewer: Self.viewer(.external))

    #expect(reply.codes == ["EXTERNAL_CLIENT_READ_ONLY"])
    #expect(reply.messages == [GraphQLToolkitError.externalClientReadOnly.message])
    #expect(!Self.layers(fixture).names(cwd: nil).contains("custom"))
  }

  /// A save of a device of the user writes the user file.
  @Test func aUserDeviceCanSaveAProfile() async throws {
    let fixture = try SettingsGraphFixture(label: "models-files-device-save")

    let reply = try await ModelsGraphTests.run(
      Self.graph(fixture), Self.saveUserDocument, viewer: Self.viewer(.userDevice))

    #expect(reply.codes.isEmpty, "\(reply.text)")
    #expect(Self.layers(fixture).names(cwd: nil).contains("custom"))
  }

  // MARK: - removeProfile

  /// A remove deletes the user file.
  @Test func aDeleteRemovesTheUserProfile() async throws {
    let fixture = try await Self.savedProfileFixture(label: "models-files-delete")

    let reply = try await ModelsGraphTests.run(Self.graph(fixture), Self.removeUserDocument)

    #expect(Self.removedTheUserProfile(reply), "\(reply.text)")
    #expect(!Self.layers(fixture).names(cwd: nil).contains("custom"))
  }

  /// A remove of a profile that the layer has no file of is refused.
  @Test func aDeleteWithNoFileIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "models-files-delete-none")

    let reply = try await ModelsGraphTests.run(Self.graph(fixture), Self.removeUserDocument)

    #expect(reply.codes == ["NOT_FOUND"])
  }

  /// A remove in a child agent run is refused, and the file stays.
  @Test func aChildRunCannotDeleteAProfile() async throws {
    let fixture = try await Self.savedProfileFixture(label: "models-files-child-delete")

    let reply = try await ModelsGraphTests.run(
      Self.graph(fixture, isChildRun: true), Self.removeUserDocument)

    #expect(reply.codes == [ChildAgentRun.refusalCode])
    #expect(Self.layers(fixture).names(cwd: nil).contains("custom"))
  }

  /// A remove of an external client is refused, and the file stays.
  @Test func anExternalClientCannotDeleteAProfile() async throws {
    let fixture = try await Self.savedProfileFixture(label: "models-files-external-delete")

    let reply = try await ModelsGraphTests.run(
      Self.graph(fixture), Self.removeUserDocument, viewer: Self.viewer(.external))

    #expect(reply.codes == ["EXTERNAL_CLIENT_READ_ONLY"])
    #expect(reply.messages == [GraphQLToolkitError.externalClientReadOnly.message])
    #expect(Self.layers(fixture).names(cwd: nil).contains("custom"))
  }

  /// A remove of a device of the user deletes the user file.
  @Test func aUserDeviceCanDeleteAProfile() async throws {
    let fixture = try await Self.savedProfileFixture(label: "models-files-device-delete")

    let reply = try await ModelsGraphTests.run(
      Self.graph(fixture), Self.removeUserDocument, viewer: Self.viewer(.userDevice))

    #expect(Self.removedTheUserProfile(reply), "\(reply.text)")
    #expect(!Self.layers(fixture).names(cwd: nil).contains("custom"))
  }

  // MARK: - Changes

  /// A save gives a PROFILE change that applies at the next launch.
  @Test func aSaveGivesAProfileChange() async throws {
    let fixture = try SettingsGraphFixture(label: "models-files-change")
    let graph = Self.graph(fixture)
    var events = try await graph.subscribe(
      query: ModelsGraphTests.changesDocument, variables: [:], operationName: nil, viewer: nil
    ).makeAsyncIterator()

    // A refused save gives no change, and the read of the change would wait for ever.
    let save = try await ModelsGraphTests.run(graph, Self.saveUserDocument)
    try #require(save.codes.isEmpty, "\(save.text)")

    let change = try await ModelsGraphTests.next(&events)
    #expect(change["reason"] as? String == "PROFILE")
    #expect(change["appliesAt"] as? String == "NEXT_LAUNCH")
  }
}

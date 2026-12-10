import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import GraphQL
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The catalog shape of the noun `profile` on the `models` endpoint (TestudoApp
/// D250, D251): `profile(id:cwd:)`, `addProfile`, `updateProfile`,
/// `removeProfile`, and the correction of each old name, because a document is
/// strict.
@Suite struct ModelsGraphProfileCatalogTests {
  // MARK: - Fixture

  /// The standard model of each profile that a test writes.
  private static let model = "mlx-community/Qwen3-4B-4bit"

  /// The standard model that a test changes a profile to.
  private static let otherModel = "mlx-community/Qwen3-8B-4bit"

  /// The values of a profile with each key, which a test of an add writes. No
  /// two slots have the same model, and no value is the default of its key.
  enum FullProfile {
    /// The `description` key.
    static let description = "new"

    /// The model of the `standard` key.
    static let standard = "owner/standard"

    /// The model of the `flash` key.
    static let flash = "owner/flash"

    /// The model of the `embedding` key.
    static let embedding = "owner/embedding"

    /// The model of the `decision` key.
    static let decision = "owner/decision"

    /// The `context` key, in tokens.
    static let context = 8_192

    /// The `decisionContext` key, in tokens.
    static let decisionContext = 4_096

    /// The `kvBits` key.
    static let kvBits = 8

    /// The `cluster` key.
    static let cluster = "off"

    /// The `requires` key.
    static let requires = "0.0.1"
  }

  /// The text of a profile file with a comment and two keys.
  static let fileText = "# Mine.\ndescription: mine\nstandard:\n  - \(model)\n"

  /// The text of a profile file that is not YAML.
  static let brokenText = "standard: ["

  /// The name of the golden file of the schema, under `Tests/Fixtures`.
  private static let goldenFileName = "models.graphql"

  /// The folders and the endpoint of one test.
  struct Catalog {
    /// The settings folders.
    let fixture: SettingsGraphFixture

    /// The endpoint over ``fixture``.
    let graph: ModelsGraph

    /// Makes the folders and the endpoint.
    ///
    /// - Parameters:
    ///   - label: The label of the folders.
    ///   - userFile: The text of the user file of the profile `custom`, or
    ///     `nil` for no file.
    ///   - isChildRun: Whether each call runs in a child agent run.
    ///   - fit: The fit estimate, or `nil` for none.
    init(
      _ label: String, userFile: String? = nil, isChildRun: Bool = false,
      fit: ModelsGraphTests.StubFit? = nil
    ) throws {
      fixture = try SettingsGraphFixture(
        label: "models-catalog-\(label)", secretStore: InMemorySecretStore(), profiles: .marketplace
      )
      graph = ModelsGraph(
        store: fixture.store, storage: ModelsGraphTests.builtinStorage(), fitEstimator: fit,
        isChildRun: { isChildRun })
      if let userFile {
        try writeProfileFile(named: "custom", contents: userFile, in: fixture.userRoot)
      }
    }

    /// The URL of the user file of a profile.
    ///
    /// - Parameter name: The name of the profile.
    /// - Returns: The file.
    func userFile(_ name: String = "custom") throws -> URL {
      try fixture.userRoot.appendingPathComponent(
        "\(ProfileFile.folderName)/\(name).\(ProfileFile.fileExtension)")
    }

    /// The text of the user file of a profile.
    ///
    /// - Parameter name: The name of the profile.
    /// - Returns: The text.
    func userText(_ name: String = "custom") throws -> String {
      try String(contentsOf: userFile(name), encoding: .utf8)
    }

    /// The profile `custom` of the user layer, as the store reads it.
    ///
    /// - Returns: The profile.
    func custom() throws -> ProfileDefinition {
      try ProfileLayers(settingsFolders: fixture.store.settingsFolders).read("custom", cwd: nil)
    }

    /// Checks that the user file of the profile `custom` has each value of
    /// ``FullProfile``.
    func expectFullProfile() throws {
      let file = try ProfileFile.contents(
        ofText: userText(), name: "custom", path: userFile().path)
      let profile = file.definition
      #expect(profile.description == FullProfile.description)
      #expect(profile.standard.map(\.stringValue) == [FullProfile.standard])
      #expect(profile.flash.map(\.stringValue) == [FullProfile.flash])
      #expect(profile.embedding.map(\.stringValue) == [FullProfile.embedding])
      #expect(profile.decision.map(\.stringValue) == [FullProfile.decision])
      #expect(profile.context == FullProfile.context)
      #expect(profile.decisionContext == FullProfile.decisionContext)
      #expect(profile.kvCacheQuantization == .bits8)
      #expect(profile.cluster == .off)
      #expect(try file.requires == AgentVersion(parsing: FullProfile.requires))
    }

    /// Runs a document.
    ///
    /// - Parameters:
    ///   - document: The document.
    ///   - viewer: The client. The default is a person (``PersonViewer/device``).
    /// - Returns: The reply.
    func run(_ document: String, viewer: GraphQLViewer? = PersonViewer.device) async throws
      -> GraphQLReply
    {
      try await ModelsGraphTests.run(graph, document, viewer: viewer)
    }

    /// Adds the profile `custom` to the project layer of the first directory
    /// of the fixture.
    ///
    /// - Returns: The path of the directory.
    func addProjectProfile() async throws -> String {
      let cwd = fixture.firstDirectory.path
      let reply = try await run(
        """
        mutation { addProfile(input: {id: "custom", layer: PROJECT, cwd: "\(cwd)", \
        standard: ["\(ModelsGraphProfileCatalogTests.model)"]}) { id } }
        """)
      try #require(reply.codes.isEmpty, "\(reply.text)")
      return cwd
    }
  }

  /// The name of the layer of a profile row.
  ///
  /// - Parameter profile: The row, with the selection `layer { name }`.
  /// - Returns: The name, or `nil` when the row has no such object.
  static func layerName(_ profile: [String: Any]) -> String? {
    (profile["layer"] as? [String: Any])?["name"] as? String
  }

  // MARK: - Query.profile

  /// `profile(id:)` gives the profile of the first layer that has the id.
  @Test func aProfileQueryGivesTheProfileThatWins() async throws {
    let catalog = try Catalog("show", userFile: Self.fileText)

    let reply = try await catalog.run(
      #"{ profile(id: "custom") { id name layer { name root } description path } }"#)

    let profile = try reply.object("profile")
    #expect(profile["id"] as? String == "custom")
    #expect(profile["name"] as? String == "custom")
    #expect(profile["description"] as? String == "mine")
    let layer = try #require(profile["layer"] as? [String: String])
    #expect(layer["name"] == "USER")
    let path = try #require(profile["path"] as? String)
    let root = try #require(layer["root"])
    #expect(path == "\(root)/\(ProfileFile.folderName)/custom.\(ProfileFile.fileExtension)")
    #expect(try String(contentsOfFile: path, encoding: .utf8) == Self.fileText)
  }

  /// `profile(id:cwd:)` reads the project layer of the working directory.
  @Test func aProfileQueryReadsTheProjectLayer() async throws {
    let catalog = try Catalog("show-project")
    let cwd = try await catalog.addProjectProfile()

    let reply = try await catalog.run(
      #"{ here: profile(id: "custom", cwd: "\#(cwd)") { layer { name } } none: profile(id: "custom") { name } }"#
    )

    #expect(try Self.layerName(reply.object("here")) == "PROJECT")
    #expect(reply.data?["none"] is NSNull)
  }

  /// `marketplaceId` of a profile is the id of its marketplace, and null for
  /// a profile of the user layer or the project layer.
  @Test func onlyAMarketplaceProfileHasAMarketplaceId() async throws {
    let catalog = try Catalog("marketplace-id")
    try writeProfileFile(named: "mine", contents: Self.fileText, in: catalog.fixture.userRoot)
    let cwd = try await catalog.addProjectProfile()

    let reply = try await catalog.run(
      #"""
      { marketplace: profile(id: "large", cwd: "\#(cwd)") { marketplaceId }
        user: profile(id: "mine", cwd: "\#(cwd)") { marketplaceId }
        project: profile(id: "custom", cwd: "\#(cwd)") { marketplaceId } }
      """#)

    let marketplaceId = try reply.object("marketplace")["marketplaceId"] as? String
    #expect(marketplaceId == ProfileMarketplaceFixture.marketplaceId)
    #expect(try reply.object("user")["marketplaceId"] is NSNull)
    #expect(try reply.object("project")["marketplaceId"] is NSNull)
  }

  /// `content` of a profile is the full text of the file that `path` names,
  /// in each layer.
  @Test func theContentIsTheTextOfTheFileInEachLayer() async throws {
    let catalog = try Catalog("content")
    try writeProfileFile(named: "mine", contents: Self.fileText, in: catalog.fixture.userRoot)
    let cwd = try await catalog.addProjectProfile()

    let reply = try await catalog.run(
      #"{ profiles(cwd: "\#(cwd)") { items { path content layer { name } } } }"#)

    let rows = try #require(
      (reply.data?["profiles"] as? [String: Any])?["items"] as? [[String: Any]], "\(reply.text)")
    #expect(Set(rows.compactMap(Self.layerName)) == ["PROJECT", "USER", "MARKETPLACE"])
    for row in rows {
      let path = try #require(row["path"] as? String)
      #expect(try row["content"] as? String == String(contentsOfFile: path, encoding: .utf8))
    }
  }

  /// The list reads the content of a file only when the query selects
  /// `content`: a file that goes after its row is made fails only such a
  /// query.
  @Test(arguments: [("name", []), ("name content", ["INVALID_PROFILE"])])
  func theListReadsTheContentOnlyWhenTheQuerySelectsIt(fields: String, codes: [String]) async throws
  {
    let catalog = try Catalog("content-late", userFile: Self.fileText)
    let file = try catalog.userFile()
    let graph = ModelsGraph(
      store: catalog.fixture.store, storage: ModelsGraphTests.builtinStorage(),
      fitEstimator: FileRemovingFit(file: file))

    let reply = try await ModelsGraphTests.run(graph, "{ profiles { items { \(fields) } } }")

    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(reply.codes == codes, "\(reply.text)")
  }

  /// `profile(id:)` of an id that no layer has gives null and no error.
  @Test func aProfileQueryOfAnUnknownIdGivesNull() async throws {
    let reply = try await Catalog("show-none").run(#"{ profile(id: "none") { name } }"#)

    #expect(reply.codes.isEmpty, "\(reply.text)")
    #expect(reply.data?["profile"] is NSNull)
  }

  // MARK: - addProfile

  /// An add with no layer writes each key to the user file.
  @Test func anAddWritesTheKeysToTheUserLayer() async throws {
    let catalog = try Catalog("add")

    let reply = try await catalog.run(
      """
      mutation { addProfile(input: {id: "custom", description: "\(FullProfile.description)", \
      standard: ["\(FullProfile.standard)"], flash: ["\(FullProfile.flash)"], \
      embedding: ["\(FullProfile.embedding)"], decision: ["\(FullProfile.decision)"], \
      context: \(FullProfile.context), decisionContext: \(FullProfile.decisionContext), \
      kvBits: \(FullProfile.kvBits), cluster: "\(FullProfile.cluster)", \
      requires: "\(FullProfile.requires)"}) { layer { name } } }
      """)

    #expect(try Self.layerName(reply.object("addProfile")) == "USER")
    try catalog.expectFullProfile()
  }

  /// An add with `content` writes the text as it is.
  @Test func anAddWritesTheContentAsItIs() async throws {
    let catalog = try Catalog("add-content")

    let reply = try GraphQLReply(
      try await catalog.graph.execute(
        query: "mutation($input: AddProfileInput!) { addProfile(input: $input) { description } }",
        variables: ["input": ["id": "custom", "content": .string(Self.fileText)]],
        operationName: nil, viewer: PersonViewer.device))

    #expect(reply.codes.isEmpty, "\(reply.text)")
    #expect(try catalog.userText() == Self.fileText)
  }

  /// An add of an id that the layer has is refused, and the file stays.
  @Test func anAddOfAnIdThatTheLayerHasIsRefused() async throws {
    let catalog = try Catalog("add-exists", userFile: Self.fileText)

    let reply = try await catalog.run(
      #"mutation { addProfile(input: {id: "custom", standard: ["\#(Self.otherModel)"]}) { id } }"#)

    #expect(reply.codes == ["PROFILE_EXISTS"])
    #expect(try catalog.userText() == Self.fileText)
  }

  /// An add of an id that only the marketplace layer has overrides it.
  @Test func anAddOverridesAMarketplaceProfile() async throws {
    let reply = try await Catalog("add-override").run(
      #"mutation { addProfile(input: {id: "large", standard: ["\#(Self.model)"]}) { layer { name } } }"#
    )

    #expect(try Self.layerName(reply.object("addProfile")) == "USER")
  }

  /// An add with `content` and a separate key is refused, because `content`
  /// is in place of the keys.
  @Test func anAddWithContentAndAKeyIsRefused() async throws {
    let catalog = try Catalog("add-both")

    let reply = try await catalog.run(
      #"mutation { addProfile(input: {id: "custom", content: "standard: [a/b]", description: "x"}) { id } }"#
    )

    #expect(reply.codes == ["INVALID_PROFILE"])
    #expect(try !FileManager.default.fileExists(atPath: catalog.userFile().path))
  }

  // MARK: - updateProfile

  /// An update changes the given keys, and each other key stays.
  @Test func anUpdateChangesOnlyTheGivenKeys() async throws {
    let catalog = try Catalog("update", userFile: Self.fileText)

    let reply = try await catalog.run(
      #"mutation { updateProfile(input: {id: "custom", standard: ["\#(Self.otherModel)"]}) { description } }"#
    )

    #expect(try reply.object("updateProfile")["description"] as? String == "mine")
    let profile = try catalog.custom()
    #expect(profile.standard.map(\.stringValue) == [Self.otherModel])
    #expect(profile.description == "mine")
  }

  /// An update with no key changes no byte of the file.
  @Test func anUpdateWithNoKeyKeepsTheFile() async throws {
    let catalog = try Catalog("update-none", userFile: Self.fileText)

    let reply = try await catalog.run(#"mutation { updateProfile(input: {id: "custom"}) { id } }"#)

    #expect(try reply.object("updateProfile")["id"] as? String == "custom")
    #expect(try catalog.userText() == Self.fileText)
  }

  /// An update with `content` replaces a file that does not decode.
  @Test func anUpdateWithContentReplacesABrokenFile() async throws {
    let catalog = try Catalog("update-content", userFile: Self.brokenText)

    let reply = try await catalog.run(
      #"mutation { updateProfile(input: {id: "custom", content: "standard: [\#(Self.model)]"}) { id } }"#
    )

    #expect(reply.codes.isEmpty, "\(reply.text)")
    #expect(try catalog.custom().standard.map(\.stringValue) == [Self.model])
  }

  /// An update of a key of a file that does not decode is refused, and the
  /// file stays.
  @Test func anUpdateOfAKeyOfABrokenFileIsRefused() async throws {
    let catalog = try Catalog("update-broken", userFile: Self.brokenText)

    let reply = try await catalog.run(
      #"mutation { updateProfile(input: {id: "custom", description: "x"}) { id } }"#)

    #expect(reply.codes == ["INVALID_PROFILE"])
    #expect(try catalog.userText() == Self.brokenText)
  }

  /// An update of a profile that only the marketplace layer has is refused,
  /// and writes no user file.
  @Test func anUpdateOfAMarketplaceProfileWritesNoFile() async throws {
    let catalog = try Catalog("update-absent")

    let reply = try await catalog.run(
      #"mutation { updateProfile(input: {id: "large", description: "x"}) { id } }"#)

    #expect(reply.codes == ["PROFILE_READ_ONLY"])
    #expect(try !FileManager.default.fileExists(atPath: catalog.userFile("large").path))
  }

  /// An update gives the fit of the new models, also when an earlier read
  /// has the fit of the old models.
  @Test func anUpdateGivesTheFitOfTheNewModels() async throws {
    let fit = ModelsGraphTests.StubFit()
    let catalog = try Catalog("update-fit", userFile: Self.fileText, fit: fit)
    _ = try await catalog.run(#"{ profile(id: "custom") { fit } }"#)

    _ = try await catalog.run(
      #"mutation { updateProfile(input: {id: "custom", standard: ["\#(Self.otherModel)"]}) { fit } }"#
    )

    #expect(fit.calls.withLock { $0 } == ["custom", "custom"])
  }

  /// An update with no layer changes the file of the highest writable layer
  /// that has the profile.
  @Test func anUpdateWithNoLayerChangesTheHighestLayerThatHasTheProfile() async throws {
    let catalog = try Catalog("update-held", userFile: Self.fileText)
    let cwd = try await catalog.addProjectProfile()

    let reply = try await catalog.run(
      #"mutation { updateProfile(input: {id: "custom", cwd: "\#(cwd)", description: "x"}) { description layer { name } } }"#
    )

    let profile = try reply.object("updateProfile")
    #expect(Self.layerName(profile) == "PROJECT")
    #expect(profile["description"] as? String == "x")
    #expect(try catalog.userText() == Self.fileText)
  }

  /// An update with no layer changes the user file when the project layer of
  /// `cwd` does not have the profile.
  @Test func anUpdateWithNoLayerFallsToTheUserLayer() async throws {
    let catalog = try Catalog("update-held-user", userFile: Self.fileText)
    let cwd = catalog.fixture.firstDirectory.path

    let reply = try await catalog.run(
      #"mutation { updateProfile(input: {id: "custom", cwd: "\#(cwd)", description: "x"}) { layer { name } } }"#
    )

    #expect(try Self.layerName(reply.object("updateProfile")) == "USER")
    #expect(try catalog.custom().description == "x")
  }

  // MARK: - removeProfile

  /// A remove with no layer removes the file of the highest writable layer
  /// that has the profile, and the user file applies again.
  @Test func aRemoveWithNoLayerRemovesFromTheHighestLayerThatHasTheProfile() async throws {
    let catalog = try Catalog("remove-held", userFile: Self.fileText)
    let cwd = try await catalog.addProjectProfile()

    let reply = try await catalog.run(
      #"mutation { removeProfile(input: {id: "custom", cwd: "\#(cwd)"}) { layer profile { layer { name } } } }"#
    )

    let payload = try reply.object("removeProfile")
    #expect(payload["layer"] as? String == "PROJECT")
    #expect(Self.layerName(try #require(payload["profile"] as? [String: Any])) == "USER")
    #expect(try catalog.userText() == Self.fileText)
  }

  /// A remove gives the id, the layer, and null when no layer has the id.
  @Test func aRemoveGivesNullWhenNoProfileApplies() async throws {
    let catalog = try Catalog("remove", userFile: Self.fileText)

    let reply = try await catalog.run(
      #"mutation { removeProfile(input: {id: "custom"}) { id layer profile { name } } }"#)

    let payload = try reply.object("removeProfile")
    #expect(payload["id"] as? String == "custom")
    #expect(payload["layer"] as? String == "USER")
    #expect(payload["profile"] is NSNull)
    #expect(try !FileManager.default.fileExists(atPath: catalog.userFile().path))
  }

  /// A remove of an override gives the marketplace profile that applies
  /// again.
  @Test func aRemoveGivesTheProfileThatAppliesAfterIt() async throws {
    let catalog = try Catalog("remove-override")
    try writeProfileFile(named: "large", contents: Self.fileText, in: catalog.fixture.userRoot)

    let reply = try await catalog.run(
      #"mutation { removeProfile(input: {id: "large", layer: USER}) { profile { layer { name } } } }"#
    )

    let profile = try #require(reply.object("removeProfile")["profile"] as? [String: Any])
    #expect(Self.layerName(profile) == "MARKETPLACE")
  }

  // MARK: - The old fields

  /// `saveProfile` replaces a file, and gives the profile that it wrote,
  /// also when the project layer of `cwd` has the name.
  @Test func aSaveGivesTheProfileThatItWrote() async throws {
    let catalog = try Catalog("save", userFile: Self.fileText)
    let cwd = try await catalog.addProjectProfile()

    let reply = try await catalog.run(
      """
      mutation { saveProfile(name: "custom", profile: {standard: ["\(Self.model)"], description: "saved"}, \
      layer: USER, cwd: "\(cwd)") { layer { name } description } }
      """)

    let saved = try reply.object("saveProfile")
    #expect(Self.layerName(saved) == "USER")
    #expect(saved["description"] as? String == "saved")
  }

  /// `profileNotes` is not an alias: it keeps its own type.
  @Test func profileNotesStaysItsOwnField() async throws {
    let catalog = try Catalog("profile-notes", userFile: Self.fileText)
    try writeProfileFile(
      named: "newer", contents: "requires: 999.0.0\n" + Self.fileText, in: catalog.fixture.userRoot)

    let notes = try await catalog.run("{ profileNotes { name requires } }")

    #expect(
      notes.data?["profileNotes"] as? [[String: String]]
        == [["name": "newer", "requires": "999.0.0"]], "\(notes.text)")
    #expect(notes.codes.isEmpty)
  }

  // MARK: - The callers that cannot write

  /// One document of each new mutation.
  static let mutations = [
    #"mutation { addProfile(input: {id: "other", standard: ["a/b"]}) { id } }"#,
    #"mutation { updateProfile(input: {id: "custom", description: "x"}) { id } }"#,
    #"mutation { removeProfile(input: {id: "custom"}) { id } }"#,
  ]

  /// A child agent run cannot call a new mutation (D193).
  @Test(arguments: mutations) func aChildRunCannotChangeAProfile(document: String) async throws {
    let catalog = try Catalog("child", userFile: Self.fileText, isChildRun: true)

    let reply = try await catalog.run(document)

    #expect(reply.codes == [ChildAgentRun.refusalCode])
    #expect(try catalog.userText() == Self.fileText)
    #expect(try !FileManager.default.fileExists(atPath: catalog.userFile("other").path))
  }

  /// An external client cannot call a new mutation.
  @Test(arguments: mutations) func anExternalClientCannotChangeAProfile(document: String)
    async throws
  {
    let catalog = try Catalog("external", userFile: Self.fileText)

    let reply = try await catalog.run(
      document, viewer: GraphQLViewer(clientId: "external", trust: .external))

    #expect(reply.codes == [GraphQLToolkitError.externalClientReadOnly.code])
    #expect(try catalog.userText() == Self.fileText)
    #expect(try !FileManager.default.fileExists(atPath: catalog.userFile("other").path))
  }

  // MARK: - The old names

  /// One old name of a field, an argument or an `input` field: a name that
  /// the endpoint rewrote before the strict documents of Extras.
  struct Alias: Sendable, CustomTestStringConvertible {
    /// The old name.
    let from: String

    /// The name of the schema.
    let to: String

    /// The document that uses the old name.
    let document: String

    /// The old name and its document, for the report of the test.
    var testDescription: String { "\(from): \(document)" }

    /// Checks that a reply refuses the old name with a correction that
    /// names the name of the schema.
    ///
    /// - Parameter reply: The reply of ``document``.
    func expectCorrection(in reply: GraphQLReply) {
      #expect(Set(reply.codes) == [GraphQLReply.validationFailedCode], "\(reply.text)")
      #expect(reply.corrections.contains { $0.contains("\"\(to)\"") }, "\(reply.text)")
    }
  }

  /// Each old name of a query and of a mutation. Each name hint of
  /// ``ModelsGraph/nameHints`` has a case here or in ``subscriptionAliases``.
  static let aliases = rootAliases + inputAliases

  /// The document of a mutation of each profile `input` type, with `FIELD` in
  /// the place of one input field: `addProfile`, `updateProfile` and
  /// `removeProfile`.
  private static let profileInputDocuments = [
    #"mutation { addProfile(input: {FIELD, standard: ["a/b"]}) { id } }"#,
    #"mutation { updateProfile(input: {FIELD, description: "x"}) { id } }"#,
    #"mutation { removeProfile(input: {FIELD}) { id } }"#,
  ]

  /// The old names of an input field at each profile `input` type: the id,
  /// the text and the layer. For the text and the layer, the document also
  /// gives the real id.
  private static let inputAliases: [Alias] =
    ["name", "profileName", "profileId", "profileID"].flatMap { name in
      profileInputDocuments.map { document in
        Alias(
          from: name, to: "id",
          document: document.replacingOccurrences(of: "FIELD", with: #"\#(name): "custom""#))
      }
    }
    + profileInputDocuments.prefix(2).map { document in
      Alias(
        from: "text", to: "content",
        document: document.replacingOccurrences(
          of: "FIELD", with: #"id: "custom", text: "standard: [a/b]""#))
    }
    + ["source", "target"].flatMap { name in
      profileInputDocuments.map { document in
        Alias(
          from: name, to: "layer",
          document: document.replacingOccurrences(
            of: "FIELD", with: #"id: "custom", \#(name): USER"#))
      }
    }

  /// Each old name of a root field and of the argument of `profile`.
  private static let rootAliases = [
    Alias(from: "slots", to: "models", document: "{ slots { slot } }"),
    Alias(from: "modelProfiles", to: "profiles", document: "{ modelProfiles { items { name } } }"),
    Alias(from: "presets", to: "profiles", document: "{ presets { items { name } } }"),
    Alias(from: "listProfiles", to: "profiles", document: "{ listProfiles { items { name } } }"),
    Alias(from: "allProfiles", to: "profiles", document: "{ allProfiles { items { name } } }"),
    Alias(
      from: "listDiagnostics", to: "diagnostics", document: "{ listDiagnostics { items { code } } }"
    ),
    Alias(from: "getProfile", to: "profile", document: #"{ getProfile(id: "custom") { name } }"#),
    Alias(from: "showProfile", to: "profile", document: #"{ showProfile(id: "custom") { name } }"#),
    Alias(from: "name", to: "id", document: #"{ profile(name: "custom") { name } }"#),
    Alias(from: "profileName", to: "id", document: #"{ profile(profileName: "custom") { name } }"#),
    Alias(from: "profileId", to: "id", document: #"{ profile(profileId: "custom") { name } }"#),
    Alias(from: "profileID", to: "id", document: #"{ profile(profileID: "custom") { name } }"#),
    Alias(
      from: "createProfile", to: "addProfile",
      document: #"mutation { createProfile(input: {id: "new", standard: ["a/b"]}) { id } }"#),
    Alias(
      from: "editProfile", to: "updateProfile",
      document: #"mutation { editProfile(input: {id: "custom", description: "x"}) { id } }"#),
    Alias(
      from: "deleteProfile", to: "removeProfile",
      document: #"mutation { deleteProfile(input: {id: "custom"}) { id } }"#),
  ]

  /// The `filter` of `profiles` keeps each row that passes the query.
  @Test func theProfilesFilterKeepsTheRowsThatPass() async throws {
    let reply = try await Catalog("graph-filter", userFile: Self.fileText).run(
      #"{ profiles(filter: "layer:user") { items { name layer { name } } } }"#)

    let page = try #require(reply.data?["profiles"] as? [String: Any], "\(reply.text)")
    let rows = try #require(page["items"] as? [[String: Any]], "\(reply.text)")
    #expect(!rows.isEmpty)
    #expect(rows.allSatisfy { ($0["layer"] as? [String: Any])?["name"] as? String == "USER" })
  }

  /// Each name hint of the endpoint agrees with the schema, so the table
  /// builds.
  @Test func theNameHintsBuild() throws {
    #expect(try !ModelsGraph.oldNameHints().isEmpty)
  }

  /// A document is strict: each old name fails validation, and the
  /// correction names the name of the schema.
  @Test(arguments: aliases) func anOldNameGetsTheCorrection(alias: Alias) async throws {
    let reply = try await Catalog("alias", userFile: Self.fileText).run(alias.document)

    alias.expectCorrection(in: reply)
  }

  /// Each old name of the subscription and of its argument `after`.
  static let subscriptionAliases = [
    Alias(
      from: "modelChanges", to: "changes", document: "subscription { modelChanges { reason } }"),
    Alias(
      from: "profileChanges", to: "changes", document: "subscription { profileChanges { reason } }"),
    Alias(
      from: "profilesChanges", to: "changes",
      document: "subscription { profilesChanges { reason } }"),
    Alias(
      from: "since", to: "after", document: #"subscription { changes(since: "0") { reason } }"#),
  ]

  /// A subscription document is strict: each old name ends the stream with
  /// one response whose correction names the name of the schema.
  @Test(arguments: subscriptionAliases)
  func anOldSubscriptionNameGetsTheCorrection(alias: Alias) async throws {
    let catalog = try Catalog("alias-changes")
    var events = try await catalog.graph.subscribe(
      query: alias.document, variables: [:], operationName: nil, viewer: nil
    ).makeAsyncIterator()

    let reply = try GraphQLReply(try #require(try await events.next()))

    alias.expectCorrection(in: reply)
  }

  // MARK: - The schema

  /// The version of the schema is 2, because `layer` of a profile changed
  /// from an enum value to an object, and `deleteProfile` from a field with its
  /// own arguments to an alias.
  @Test func theSchemaVersionIsTwo() throws {
    #expect(try Catalog("version").graph.version == "2")
  }

  /// Each type, field, argument and enum value of the schema has a
  /// description.
  @Test func eachPartOfTheSchemaHasADescription() throws {
    let schema = try buildSchema(source: Catalog("descriptions").graph.schema)

    #expect(try GraphQLSchemaDescriptions.undescribed(in: schema) == [])
  }

  /// The SDL schema is the schema in the golden file.
  @Test func theSchemaMatchesTheGoldenFile() throws {
    let goldenFile = try PackageRoot.directory()
      .appendingPathComponent("Tests/Fixtures")
      .appendingPathComponent(Self.goldenFileName)
    let schema = try Catalog("golden").graph.schema

    #expect(GraphQLSchemaGolden.problems(of: schema, against: goldenFile) == [])
  }
}

/// A fit estimate that removes a file. The endpoint asks for the fit of a
/// profile after it decodes the file of the profile.
private struct FileRemovingFit: ProfileFitEstimating {
  /// The file to remove.
  let file: URL

  func fitReport(of _: ProfileDefinition) async -> ProfileFitReport {
    try? FileManager.default.removeItem(at: file)
    return ProfileFitReport(fits: true, requiredBytes: 1, contextTokens: 1, budgetBytes: 1)
  }
}

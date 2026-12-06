import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Operations
import Testing

@testable import FoundationModelsACPAgent

/// The `models` tool (TestudoApp D250, D251): the seven operations, their
/// parameters and aliases, and the engine that they share with the `models`
/// endpoint.
@Suite struct ModelsToolTests {
  // MARK: - Fixture

  /// The folders and the endpoint of a test, with the user file of the
  /// profile `custom`.
  private typealias Catalog = ModelsGraphProfileCatalogTests.Catalog

  /// The standard model of each profile that a test writes.
  private static let model = "owner/model"

  /// The drafter of the standard model in a test of a drafter.
  private static let drafter = "owner/drafter"

  /// The context window that a test writes, in tokens.
  private static let contextTokens = 8_192

  /// The parameters of `add profile` and `edit profile`: the fields of a
  /// profile file and its key.
  private static let writeParameters: Set = [
    "id", "layer", "content", "description", "standard", "flash", "embedding", "decision",
    "context",
    "decisionContext", "kvBits", "cluster", "requires",
  ]

  /// Makes a catalog with the user file of `custom`.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - isChildRun: Whether each call runs in a child agent run.
  /// - Returns: The catalog.
  private static func catalog(_ label: String, isChildRun: Bool = false) throws -> Catalog {
    try Catalog(
      "tool-\(label)", userFile: ModelsGraphProfileCatalogTests.fileText, isChildRun: isChildRun)
  }

  /// The tool of a session in the first directory of a catalog.
  ///
  /// - Parameter catalog: The catalog.
  /// - Returns: The tool.
  private static func tool(over catalog: Catalog) throws -> ModelsTool {
    try ModelsTool(endpoint: catalog.graph, sessionDirectory: catalog.fixture.firstDirectory)
  }

  /// Runs one operation of the tool of a catalog.
  ///
  /// - Parameters:
  ///   - catalog: The catalog.
  ///   - payload: The operation and its parameters.
  /// - Returns: The answer, which must be JSON.
  private static func call(_ catalog: Catalog, _ payload: [String: Any]) async throws -> Any {
    let json = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
    let text = try await tool(over: catalog).call(arguments: GeneratedContent(json: json))
    let answer = try? JSONSerialization.jsonObject(with: Data(text.utf8))
    return try #require(answer, "\(text)")
  }

  /// Runs one operation whose answer is an object.
  private static func object(_ catalog: Catalog, _ payload: [String: Any]) async throws
    -> [String: Any]
  {
    let answer = try await call(catalog, payload)
    return try #require(answer as? [String: Any], "\(answer)")
  }

  /// Runs one operation whose answer is a list of objects.
  private static func list(_ catalog: Catalog, _ payload: [String: Any]) async throws
    -> [[String: Any]]
  {
    let answer = try await call(catalog, payload)
    return try #require(answer as? [[String: Any]], "\(answer)")
  }

  /// The code of the error of one operation.
  ///
  /// - Returns: The code, or `nil` when the operation gives an answer.
  private static func code(_ catalog: Catalog, _ payload: [String: Any]) async throws -> String? {
    do {
      _ = try await call(catalog, payload)
      return nil
    } catch let error as any CodedError {
      return error.code
    }
  }

  // MARK: - The operations

  /// The tool has exactly the operations of the contract, each with exactly
  /// its parameters.
  @Test func theToolHasTheOperationsOfTheContract() throws {
    let tool = try Self.tool(over: Self.catalog("operations"))

    let parameters = tool.operationTool.operationDescriptors.map { operation in
      (operation.opString, Set(operation.parameters.map(\.name)))
    }

    #expect(
      Dictionary(uniqueKeysWithValues: parameters) == [
        "list profiles": [], "show profile": ["id"], "add profile": Self.writeParameters,
        "edit profile": Self.writeParameters, "remove profile": ["id", "layer"], "list models": [],
        "list diagnostics": [],
      ])
  }

  /// The tool has the name of the endpoint, and gives the endpoint.
  @Test func theToolGivesTheEndpoint() throws {
    let catalog = try Self.catalog("endpoint")

    let tool = try Self.tool(over: catalog)

    #expect(tool.name == ModelsGraph.endpointName)
    #expect(tool.graphQLEndpoints.map { $0 as AnyObject === catalog.graph } == [true])
  }

  /// The tool does not run a GraphQL document.
  @Test func theToolRunsNoDocument() async throws {
    let text = try await Self.tool(over: Self.catalog("document")).call(
      arguments: GeneratedContent(json: #"{"query": "{ profiles { name } }"}"#))

    #expect(text.contains("Valid operations: list profiles"), "\(text)")
  }

  // MARK: - The reads

  /// `list profiles` gives each profile of the project layer of the session
  /// folder, the user layer and the marketplace layer, with a lower case layer.
  @Test func listProfilesGivesEachLayer() async throws {
    let catalog = try Self.catalog("list")
    try writeProfileFile(
      named: "here", contents: ModelsGraphProfileCatalogTests.fileText,
      in: catalog.fixture.sessionRoot(of: catalog.fixture.firstDirectory))

    let rows = try await Self.list(catalog, ["op": "list profiles"])

    let layers = rows.compactMap { row in
      (row["id"] as? String).flatMap { id in (row["layer"] as? String).map { (id, $0) } }
    }
    #expect(
      Dictionary(uniqueKeysWithValues: layers) == [
        "here": "project", "custom": "user", "large": "marketplace", "medium": "marketplace",
        "small": "marketplace",
      ])
    #expect(rows.first { $0["id"] as? String == "large" }?["selected"] as? Bool == true)
  }

  /// `list profiles` and `show profile` give the marketplace id of a
  /// marketplace profile. The field is absent for a profile of the user layer
  /// or the project layer.
  @Test(arguments: [
    ("large", ProfileMarketplaceFixture.marketplaceId), ("custom", nil), ("here", nil),
  ])
  func theReadsGiveTheMarketplaceId(id: String, marketplaceId: String?) async throws {
    let catalog = try Self.catalog("marketplace-id")
    try writeProfileFile(
      named: "here", contents: ModelsGraphProfileCatalogTests.fileText,
      in: catalog.fixture.sessionRoot(of: catalog.fixture.firstDirectory))

    let rows = try await Self.list(catalog, ["op": "list profiles"])
    let listed = try #require(rows.first { $0["id"] as? String == id })
    let shown = try await Self.object(catalog, ["op": "show profile", "id": id])

    for profile in [listed, shown] {
      #expect(profile["marketplaceId"] as? String == marketplaceId)
      #expect(profile.keys.contains("marketplaceId") == (marketplaceId != nil))
    }
  }

  /// `show profile` gives the full text of the file, the models and the
  /// findings of the profile.
  @Test func showProfileGivesTheWholeProfile() async throws {
    let catalog = try Self.catalog("show")
    let project = try catalog.fixture.sessionRoot(of: catalog.fixture.firstDirectory)
    try writeProfileFile(
      named: "custom", contents: "requires: 999.0.0\nstandard: [\(Self.model)]", in: project)

    let profile = try await Self.object(catalog, ["op": "show profile", "id": "custom"])

    #expect(profile["layer"] as? String == "user")
    #expect(profile["path"] as? String == (try catalog.userFile().path))
    #expect(profile["content"] as? String == ModelsGraphProfileCatalogTests.fileText)
    let models = try #require(profile["models"] as? [[String: Any]])
    #expect(models.first?["slot"] as? String == "STANDARD")
    let diagnostics = try #require(profile["diagnostics"] as? [[String: Any]])
    #expect(diagnostics.map { $0["code"] as? String } == ["REQUIRES_NEWER_VERSION"])
  }

  /// `show profiles` with no id gives the list (the contract).
  @Test func showProfilesWithNoIdGivesTheList() async throws {
    let catalog = try Self.catalog("show-list")

    let shown = try await Self.list(catalog, ["op": "show profiles"])
    let listed = try await Self.list(catalog, ["op": "list profiles"])

    #expect(shown as NSArray == listed as NSArray)
  }

  /// `show profile` of an id that no profile has gives `NOT_FOUND`.
  @Test func showProfileOfAnUnknownIdIsNotFound() async throws {
    #expect(
      try await Self.code(Self.catalog("show-none"), ["op": "show profile", "id": "none"])
        == "NOT_FOUND")
  }

  /// `list models` gives the fields of the `models` query. A field that is
  /// null in the endpoint is absent in the tool.
  @Test func listModelsGivesTheRowsOfTheEndpoint() async throws {
    let catalog = try Self.catalog("models")

    let rows = try await Self.list(catalog, ["op": "list models"])

    let reply = try await catalog.run(
      "{ models { slot repo path revision drafter file sizeBytes presentBytes state candidates active "
        + "restartRequired storageError } }")
    let endpointRows = try #require(reply.data?["models"] as? [[String: Any]], "\(reply.text)")
    #expect(rows as NSArray == endpointRows.map(Self.withoutNulls) as NSArray)
  }

  /// `list diagnostics` gives the fields and the values of the endpoint, for
  /// the project layer of the session folder too.
  @Test func listDiagnosticsGivesTheFindingsOfTheEndpoint() async throws {
    let catalog = try Self.catalog("diagnostics")
    let cwd = catalog.fixture.firstDirectory
    try writeProfileFile(
      named: "broken", contents: ModelsGraphProfileCatalogTests.brokenText,
      in: catalog.fixture.sessionRoot(of: cwd))

    let findings = try await Self.list(catalog, ["op": "list diagnostics"])

    let reply = try await catalog.run(
      #"{ diagnostics(cwd: "\#(cwd.path)") { code severity id path message } }"#)
    #expect(findings.count == 1)
    #expect(findings as NSArray == reply.data?["diagnostics"] as? NSArray)
  }

  /// A row with no null field.
  private static func withoutNulls(_ row: [String: Any]) -> [String: Any] {
    row.filter { !($0.value is NSNull) }
  }

  // MARK: - The changes

  /// `add profile` with no layer writes each key to the user layer.
  @Test func addProfileWritesTheKeysToTheUserLayer() async throws {
    let catalog = try Catalog("tool-add")

    let profile = try await Self.object(
      catalog,
      [
        "op": "add profile", "id": "custom", "description": "new", "standard": [Self.model],
        "context": Self.contextTokens, "kvBits": 8, "cluster": "off", "requires": "0.0.1",
      ])

    #expect(profile["layer"] as? String == "user")
    let written = try catalog.custom()
    #expect(written.description == "new")
    #expect(written.standard.map(\.stringValue) == [Self.model])
    #expect(written.context == Self.contextTokens)
    #expect(written.kvCacheQuantization != nil)
    #expect(written.cluster == .off)
    #expect(try catalog.userText().contains(ProfileFile.requiresKey))
  }

  /// A model of a slot with a drafter is the JSON text of an object.
  @Test func addProfileWritesAModelWithADrafter() async throws {
    let catalog = try Catalog("tool-add-drafter")

    _ = try await Self.object(
      catalog,
      [
        "op": "add profile", "id": "custom",
        "standard": [#"{"repo": "\#(Self.model)", "drafter": "\#(Self.drafter)"}"#],
      ])

    let standard = try #require(try catalog.custom().standard.first)
    #expect(standard.repo == Self.model)
    #expect(standard.drafter?.stringValue == Self.drafter)
  }

  /// A model of a slot that starts as an object and is not JSON is refused.
  @Test func addProfileRefusesAModelThatIsNotJSON() async throws {
    let payload: [String: Any] = ["op": "add profile", "id": "custom", "standard": ["{repo"]]

    #expect(try await Self.code(Catalog("tool-add-json"), payload) == "INVALID_PROFILE")
  }

  /// `add profile` with `content` writes the text as it is.
  @Test func addProfileWritesTheContentAsItIs() async throws {
    let catalog = try Catalog("tool-add-content")
    let text = ModelsGraphProfileCatalogTests.fileText

    _ = try await Self.object(catalog, ["op": "add profile", "id": "custom", "content": text])

    #expect(try catalog.userText() == text)
  }

  /// `layer` is lower case, and the upper case of the endpoint and
  /// `everywhere` for the user layer are accepted.
  @Test(arguments: [
    ("project", "project"), ("PROJECT", "project"), ("user", "user"), ("USER", "user"),
    ("everywhere", "user"), ("Everywhere", "user"),
  ])
  func addProfileReadsTheLayerInEachCase(layer: String, expected: String) async throws {
    let profile = try await Self.object(
      Catalog("tool-add-layer"),
      ["op": "add profile", "id": "custom", "layer": layer, "standard": [Self.model]])

    #expect(profile["layer"] as? String == expected)
  }

  /// A change with a layer that is not writable is refused.
  @Test(arguments: [("marketplace", "PROFILE_READ_ONLY"), ("other", "INVALID_PROFILE")])
  func aChangeOfAnOtherLayerIsRefused(layer: String, code: String) async throws {
    let catalog = try Self.catalog("layer")

    #expect(
      try await Self.code(catalog, ["op": "remove profile", "id": "custom", "layer": layer]) == code
    )
    #expect(try catalog.userText() == ModelsGraphProfileCatalogTests.fileText)
  }

  /// `edit profile` with no layer changes the given key of the highest
  /// writable layer that has the profile: the project layer of the session.
  @Test func editProfileChangesTheHighestLayer() async throws {
    let catalog = try Self.catalog("edit")
    _ = try await catalog.addProjectProfile()

    let profile = try await Self.object(
      catalog, ["op": "edit profile", "id": "custom", "description": "changed"])

    #expect(profile["layer"] as? String == "project")
    #expect(profile["description"] as? String == "changed")
    #expect(try catalog.userText() == ModelsGraphProfileCatalogTests.fileText)
  }

  /// `remove profile` gives the id, the layer, and the profile that applies
  /// after the remove.
  @Test func removeProfileGivesTheProfileThatAppliesAfterIt() async throws {
    let catalog = try Self.catalog("remove")
    _ = try await catalog.addProjectProfile()

    let first = try await Self.object(catalog, ["op": "remove profile", "id": "custom"])
    let second = try await Self.object(catalog, ["op": "remove profile", "id": "custom"])

    #expect(first["id"] as? String == "custom")
    #expect(first["layer"] as? String == "project")
    #expect((first["profile"] as? [String: Any])?["layer"] as? String == "user")
    #expect(second["layer"] as? String == "user")
    #expect(second["profile"] == nil)
    #expect(try !FileManager.default.fileExists(atPath: catalog.userFile().path))
  }

  /// A change of the tool gives a change to a client of the endpoint.
  @Test func aChangeOfTheToolReachesASubscriber() async throws {
    let catalog = try Self.catalog("changes")
    var events = try await catalog.graph.subscribe(
      query: ModelsGraphTests.changesDocument, variables: [:], operationName: nil, viewer: nil
    ).makeAsyncIterator()

    let removed = try await Self.object(catalog, ["op": "remove profile", "id": "custom"])
    try #require(removed["layer"] as? String == "user")

    #expect(try await ModelsGraphTests.next(&events)["reason"] as? String == "PROFILE")
  }

  /// The code of each refused change is the code of the endpoint.
  @Test(arguments: [
    ("add profile", "custom", "PROFILE_EXISTS"), ("edit profile", "none", "NOT_FOUND"),
    ("edit profile", "large", "PROFILE_READ_ONLY"), ("remove profile", "none", "NOT_FOUND"),
    ("remove profile", "large", "PROFILE_READ_ONLY"),
  ])
  func aRefusedChangeHasTheCodeOfTheEndpoint(operation: String, id: String, code: String)
    async throws
  {
    var payload: [String: Any] = ["op": operation, "id": id]
    if operation != "remove profile" {
      payload["standard"] = [Self.model]
    }

    #expect(try await Self.code(Self.catalog("refused"), payload) == code)
  }

  /// The text of an error, as the host gives it to the model, has the code
  /// and the message, and names no GraphQL field.
  @Test func theTextOfAnErrorHasTheCodeAndTheMessage() {
    let error = ModelsGraphError.profileExists(name: "custom")

    #expect("\(error)" == "PROFILE_EXISTS: \(error.message)")
    #expect(!error.message.contains("updateProfile"))
  }

  // MARK: - A child agent run

  /// A child agent run can read the profiles, the models and the findings
  /// (D193).
  @Test(arguments: ["list profiles", "show profile", "list models", "list diagnostics"])
  func aChildRunCanRead(operation: String) async throws {
    let payload =
      operation == "show profile" ? ["op": operation, "id": "custom"] : ["op": operation]

    #expect(try await Self.code(Self.catalog("child", isChildRun: true), payload) == nil)
  }

  /// A child agent run cannot change a profile (D193).
  @Test(arguments: [
    ("add profile", "new"), ("edit profile", "custom"), ("remove profile", "custom"),
  ])
  func aChildRunCannotChangeAProfile(operation: String, id: String) async throws {
    let catalog = try Self.catalog("child-change", isChildRun: true)
    var payload: [String: Any] = ["op": operation, "id": id]
    if operation != "remove profile" {
      payload["standard"] = [Self.model]
    }

    #expect(try await Self.code(catalog, payload) == ChildAgentRun.refusalCode)
    #expect(try catalog.userText() == ModelsGraphProfileCatalogTests.fileText)
  }

  // MARK: - The aliases

  /// Each verb alias of the contract, and each number of the noun, runs its
  /// operation.
  @Test(arguments: [
    "all profiles", "list profile", "get profile", "show profiles", "create profile", "new profile",
    "update profile", "change profile", "delete profile", "rm profile", "del profile", "all models",
    "list model", "all diagnostics",
  ])
  func aVerbAliasRunsItsOperation(operation: String) async throws {
    var payload: [String: Any] = ["op": operation]
    if !operation.hasPrefix("all"), !operation.hasPrefix("list") {
      let isNew = ["create profile", "new profile"].contains(operation)
      payload["id"] = isNew ? "new" : "custom"
      payload["content"] =
        isNew || ["update profile", "change profile"].contains(operation)
        ? ModelsGraphProfileCatalogTests.fileText : nil
    }

    #expect(try await Self.code(Self.catalog("verb"), payload) == nil)
  }

  /// `delete profile` removes the file.
  @Test func deleteProfileRemovesTheFile() async throws {
    let catalog = try Self.catalog("delete")

    _ = try await Self.object(catalog, ["op": "delete profile", "id": "custom"])

    #expect(try !FileManager.default.fileExists(atPath: catalog.userFile().path))
  }

  /// Each parameter has the aliases of the one table of the noun.
  @Test func eachParameterHasTheAliasesOfTheTable() throws {
    let tool = try Self.tool(over: Self.catalog("aliases"))

    let profileParameters = tool.operationTool.operationDescriptors
      .filter { $0.noun == ModelsNouns.profile.singular }.flatMap(\.parameters)

    #expect(!profileParameters.isEmpty)
    for parameter in profileParameters {
      #expect(
        parameter.aliases == ModelsNouns.profile.parameters[parameter.name] ?? [],
        "\(parameter.name)")
    }
  }

  /// Each parameter alias of the contract gives its value.
  @Test(arguments: [
    ("name", "source", "text"), ("profileName", "target", "text"),
    ("profileId", "layer", "content"),
    ("profileID", "layer", "content"),
  ])
  func aParameterAliasGivesItsValue(id: String, layer: String, content: String) async throws {
    let catalog = try Catalog("tool-alias")

    let profile = try await Self.object(
      catalog,
      [
        "op": "add profile", id: "custom", layer: "user",
        content: ModelsGraphProfileCatalogTests.fileText,
      ])

    #expect(profile["id"] as? String == "custom")
    #expect(try catalog.userText() == ModelsGraphProfileCatalogTests.fileText)
  }
}

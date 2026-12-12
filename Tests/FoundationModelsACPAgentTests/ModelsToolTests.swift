import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMetadataRegistry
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
  typealias Catalog = ModelsGraphProfileCatalogTests.Catalog

  /// The values of a profile with each key.
  private typealias FullProfile = ModelsGraphProfileCatalogTests.FullProfile

  /// The standard model of each profile that a test writes.
  private static let model = "owner/model"

  /// The drafter of the standard model in a test of a drafter.
  private static let drafter = "owner/drafter"

  /// The slots of a profile, in the order of the rows.
  private static let slots = ["STANDARD", "FLASH", "EMBEDDING", "DECISION"]

  /// The fields of a model that the endpoint gives for a slot of a profile and
  /// for a slot of the selected profile.
  static let modelFields =
    "slot repo path revision drafter file sizeBytes presentBytes state storageError"

  /// The number of profiles of the marketplace layer: the default profiles
  /// `large`, `medium` and `small` of the skills marketplace.
  private static let marketplaceProfileCount = 3

  /// The parameters of `add profile` and `edit profile`: the fields of a
  /// profile file and its key.
  private static let writeParameters: Set = [
    "id", "layer", "content", "description", "standard", "flash", "embedding", "decision",
    "context",
    "decisionContext", "kvBits", "cluster", "requires",
  ]

  /// A read operation, and the values of one field that only its answer has.
  struct Read: Sendable {
    /// The name of the operation.
    let operation: String

    /// The other names of the operation.
    let aliases: [String]

    /// The `id` parameter, or `nil` for none.
    var id: String?

    /// The name of the field.
    let field: String

    /// The values of the field in the rows of the answer, in a catalog of
    /// ``ModelsToolTests/readCatalog(_:)``.
    let values: Set<String?>

    /// Runs the read with one of its names, and checks that the answer is the
    /// answer of ``operation``.
    ///
    /// - Parameters:
    ///   - name: The name of the operation in the call.
    ///   - catalog: The catalog, from
    ///     ``ModelsToolTests/readCatalog(_:)``.
    func check(as name: String, in catalog: ModelsGraphProfileCatalogTests.Catalog) async throws {
      var payload = ["op": name]
      payload["id"] = id

      let answer = try await ModelsToolTests.call(catalog, payload)

      #expect(ModelsToolTests.values(of: field, in: answer) == values, "\(answer)")
    }
  }

  /// Each read operation. No two answers have the same values of a field.
  private static let reads = [
    Read(
      operation: "list profiles", aliases: ["all profiles", "list profile"], field: "id",
      values: ["custom", "large", "medium", "small"]),
    Read(
      operation: "show profile", aliases: ["get profile", "show profiles"], id: "custom",
      field: "content", values: [ModelsGraphProfileCatalogTests.fileText]),
    Read(
      operation: "list models", aliases: ["all models", "list model"], field: "slot",
      values: Set(slots)),
    Read(
      operation: "list diagnostics", aliases: ["all diagnostics"], field: "code",
      values: ["DECODE_FAILURE"]),
  ]

  /// Makes a catalog with the user file of `custom`.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  /// - Returns: The catalog.
  static func catalog(_ label: String) throws -> Catalog {
    try Catalog("tool-\(label)", userFile: ModelsGraphProfileCatalogTests.fileText)
  }

  /// Makes a catalog with the user file of `custom`, and one profile file in
  /// the project layer of the session folder.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - name: The name of the profile of the project file.
  ///   - contents: The text of the project file.
  /// - Returns: The catalog.
  static func catalog(
    _ label: String, projectProfile name: String, contents: String
  ) throws -> Catalog {
    let catalog = try catalog(label)
    try writeProfileFile(
      named: name, contents: contents,
      in: catalog.fixture.sessionRoot(of: catalog.fixture.firstDirectory))
    return catalog
  }

  /// Makes a catalog with the user file of `custom`, and the file of `broken`,
  /// which does not load, in the project layer of the session folder. Thus
  /// each read operation has an answer with a row.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  /// - Returns: The catalog.
  private static func readCatalog(_ label: String) throws -> Catalog {
    try catalog(
      label, projectProfile: "broken", contents: ModelsGraphProfileCatalogTests.brokenText)
  }

  /// The tool of a session in the first directory of a catalog.
  ///
  /// - Parameter catalog: The catalog.
  /// - Returns: The tool.
  static func tool(over catalog: Catalog) throws -> ModelsTool {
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
  static func object(_ catalog: Catalog, _ payload: [String: Any]) async throws
    -> [String: Any]
  {
    let answer = try await call(catalog, payload)
    return try #require(answer as? [String: Any], "\(answer)")
  }

  /// Runs one operation whose answer is a list of objects.
  static func list(_ catalog: Catalog, _ payload: [String: Any]) async throws
    -> [[String: Any]]
  {
    let answer = try await call(catalog, payload)
    // A paged list operation gives a page: its items and the cursor of the next page.
    if let page = answer as? [String: Any] {
      return try #require(page["items"] as? [[String: Any]], "\(answer)")
    }
    return try #require(answer as? [[String: Any]], "\(answer)")
  }

  /// The values of a field in an answer.
  ///
  /// - Parameters:
  ///   - field: The name of the field.
  ///   - answer: A list of objects, or one object.
  /// - Returns: The text of the field of each object, with `nil` for an object
  ///   that has no such text.
  private static func values(of field: String, in answer: Any) -> Set<String?> {
    let items = (answer as? [String: Any])?["items"]
    let rows = items as? [Any] ?? answer as? [Any] ?? [answer]
    return Set(rows.map { ($0 as? [String: Any])?[field] as? String })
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
        "list profiles": ["limit", "cursor", "filter"], "show profile": ["id"], "add profile": Self.writeParameters,
        "edit profile": Self.writeParameters, "remove profile": ["id", "layer"],
        "list models": ["limit", "cursor"],
        "list diagnostics": ["limit", "cursor"],
      ])
  }

  /// The model view of the tool has each operation, thus a model is never cut
  /// off from a profile. Card ^6c6gtmb, which gives the `profiles` group in
  /// `sah`, moves the changes and the findings to GraphQL only.
  @Test func theModelViewHasEachOperation() throws {
    let tool = try Self.tool(over: Self.catalog("model-view"))

    #expect(
      Set(tool.operationTool.modelOperationDescriptors.map(\.opString)) == [
        "list profiles", "show profile", "list models", "list diagnostics", "add profile",
        "edit profile", "remove profile",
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
    let catalog = try Self.catalog(
      "list", projectProfile: "here", contents: ModelsGraphProfileCatalogTests.fileText)

    let rows = try await Self.list(catalog, ["op": "list profiles"])

    let layers = rows.compactMap { row in
      (row["id"] as? String).flatMap { id in (row["layer"] as? String).map { (id, $0) } }
    }
    #expect(
      Dictionary(uniqueKeysWithValues: layers) == [
        "here": "project", "custom": "user", "large": "marketplace", "medium": "marketplace",
        "small": "marketplace",
      ])
    let selected = rows.filter { $0["selected"] as? Bool == true }
    #expect(selected.map { $0["id"] as? String } == ["large"])
  }

  /// `list profiles` with a `filter` keeps each profile that passes the
  /// query, in the order of the list.
  @Test(arguments: [
    ("layer:marketplace", ["large", "medium", "small"]), ("selected:true", ["large"]),
    ("layer:user", ["custom"]),
  ])
  func listProfilesKeepsTheProfilesThatPassTheFilter(filter: String, ids: [String]) async throws {
    let catalog = try Self.catalog(
      "filter", projectProfile: "here", contents: ModelsGraphProfileCatalogTests.fileText)

    let rows = try await Self.list(catalog, ["op": "list profiles", "filter": filter])

    #expect(rows.compactMap { $0["id"] as? String } == ids)
  }

  /// A page of `list profiles` with a `filter` gives as its `total` the
  /// count of the profiles that pass the filter, not the count of the page.
  @Test func aFilteredPageGivesTheCountOfTheProfilesThatPassTheFilter() async throws {
    let catalog = try Self.catalog("filter-total")

    let page = try await Self.object(
      catalog, ["op": "list profiles", "filter": "layer:marketplace", "limit": 1])

    #expect(page["total"] as? Int == Self.marketplaceProfileCount, "\(page)")
  }

  /// A filter that does not parse gives the one code of a bad query. The
  /// error is in the middle of the text: the registry completes the end of a
  /// text that a person types (registry c4bcd92), thus `(layer:user` parses.
  @Test func aFilterThatDoesNotParseIsAnInvalidQuery() async throws {
    let payload: [String: Any] = ["op": "list profiles", "filter": "layer:user ) x"]

    #expect(try await Self.code(Self.catalog("filter-bad"), payload) == SearchQueryError.code)
  }

  /// A cursor of one filter does not open the list of another filter.
  @Test func aCursorOfAnotherFilterIsInvalid() async throws {
    let catalog = try Self.catalog("filter-cursor")
    let first = try await Self.object(
      catalog, ["op": "list profiles", "filter": "layer:marketplace", "limit": 1])
    let cursor = try #require(first["nextCursor"] as? String, "\(first)")

    let payload: [String: Any] = ["op": "list profiles", "filter": "layer:user", "cursor": cursor]

    #expect(try await Self.code(catalog, payload) == "INVALID_CURSOR")
  }

  /// `list profiles` and `show profile` give the marketplace id of a
  /// marketplace profile. The field is absent for a profile of the user layer
  /// or the project layer.
  @Test(arguments: [
    ("large", ProfileMarketplaceFixture.marketplaceId), ("custom", nil), ("here", nil),
  ])
  func theReadsGiveTheMarketplaceId(id: String, marketplaceId: String?) async throws {
    let catalog = try Self.catalog(
      "marketplace-id", projectProfile: "here", contents: ModelsGraphProfileCatalogTests.fileText)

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
    let catalog = try Self.catalog(
      "show", projectProfile: "custom", contents: "requires: 999.0.0\nstandard: [\(Self.model)]")

    let profile = try await Self.object(catalog, ["op": "show profile", "id": "custom"])

    #expect(profile["layer"] as? String == "user")
    #expect(profile["path"] as? String == (try catalog.userFile().path))
    #expect(profile["content"] as? String == ModelsGraphProfileCatalogTests.fileText)
    let models = try #require(profile["models"] as? [[String: Any]])
    let reply = try await catalog.run(
      #"{ profile(id: "custom") { models { \#(Self.modelFields) } } }"#)
    let endpointModels = try #require(
      reply.object("profile")["models"] as? [[String: Any]], "\(reply.text)")
    #expect(models.map { $0["slot"] as? String } == Self.slots)
    #expect(models as NSArray == endpointModels.map(Self.withoutNulls) as NSArray)
    let diagnostics = try #require(profile["diagnostics"] as? [[String: Any]])
    #expect(diagnostics.map { $0["code"] as? String } == ["REQUIRES_NEWER_VERSION"])
  }

  /// `show profiles` with no id gives the list (the contract).
  @Test func showProfilesWithNoIdGivesTheList() async throws {
    let catalog = try Self.catalog("show-list")

    let shown = try await Self.list(catalog, ["op": "show profiles"])
    let listed = try await Self.list(catalog, ["op": "list profiles"])

    #expect(!listed.isEmpty)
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
      "{ models { items { \(Self.modelFields) candidates active restartRequired } } }")
    let endpointRows = try #require(
      (reply.data?["models"] as? [String: Any])?["items"] as? [[String: Any]], "\(reply.text)")
    #expect(rows.map { $0["slot"] as? String } == Self.slots)
    #expect(rows as NSArray == endpointRows.map(Self.withoutNulls) as NSArray)
  }

  /// `list models` gives pages of the size of its `limit`, and the `nextCursor` of a page gives
  /// the next one. The last page has no `nextCursor`.
  @Test func listModelsGivesPagesWithACursor() async throws {
    let catalog = try Self.catalog("models-pages")
    let limit = Self.slots.count - 1

    let first = try await Self.object(catalog, ["op": "list models", "limit": limit])
    let cursor = try #require(first["nextCursor"] as? String, "\(first)")
    let last = try await Self.object(catalog, ["op": "list models", "limit": limit, "cursor": cursor])

    #expect(
      (first["items"] as? [[String: Any]])?.map { $0["slot"] as? String }
        == Array(Self.slots.prefix(limit)))
    #expect(
      (last["items"] as? [[String: Any]])?.map { $0["slot"] as? String }
        == Array(Self.slots.suffix(from: limit)))
    #expect(last["nextCursor"] == nil, "\(last)")
  }

  /// `Query.models` gives a page of the default size with no `nextCursor` while the rows
  /// fit in it, and a smaller `first` gives the next page by `after`.
  @Test func theModelsQueryGivesPagesWithACursor() async throws {
    let catalog = try Self.catalog("models-query-pages")

    let first = try await catalog.run("{ models(first: 1) { items { slot } nextCursor } }")
    let page = try #require(first.data?["models"] as? [String: Any], "\(first.text)")
    let cursor = try #require(page["nextCursor"] as? String, "\(first.text)")
    let second = try await catalog.run(
      #"{ models(first: 1, after: "\#(cursor)") { items { slot } nextCursor } }"#)
    let next = try #require(second.data?["models"] as? [String: Any], "\(second.text)")
    let all = try await catalog.run("{ models { items { slot } nextCursor } }")
    let whole = try #require(all.data?["models"] as? [String: Any], "\(all.text)")

    #expect((page["items"] as? [[String: Any]])?.map { $0["slot"] as? String } == ["STANDARD"])
    #expect((next["items"] as? [[String: Any]])?.map { $0["slot"] as? String } == ["FLASH"])
    #expect((whole["items"] as? [[String: Any]])?.count == Self.slots.count)
    #expect(whole["nextCursor"] is NSNull, "\(all.text)")
  }

  /// `list diagnostics` gives the fields and the values of the endpoint, for
  /// the project layer of the session folder too.
  @Test func listDiagnosticsGivesTheFindingsOfTheEndpoint() async throws {
    let catalog = try Self.readCatalog("diagnostics")
    let cwd = catalog.fixture.firstDirectory

    let findings = try await Self.list(catalog, ["op": "list diagnostics"])

    let reply = try await catalog.run(
      #"{ diagnostics(cwd: "\#(cwd.path)") { items { code severity id path message } } }"#)
    #expect(findings.count == 1)
    #expect(
      findings as NSArray == (reply.data?["diagnostics"] as? [String: Any])?["items"] as? NSArray)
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
        "op": "add profile", "id": "custom", "description": FullProfile.description,
        "standard": [FullProfile.standard], "flash": [FullProfile.flash],
        "embedding": [FullProfile.embedding], "decision": [FullProfile.decision],
        "context": FullProfile.context, "decisionContext": FullProfile.decisionContext,
        "kvBits": FullProfile.kvBits, "cluster": FullProfile.cluster,
        "requires": FullProfile.requires,
      ])

    #expect(profile["layer"] as? String == "user")
    try catalog.expectFullProfile()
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

  // MARK: - The aliases

  /// Each verb alias of a read, and each number of its noun, gives the answer
  /// that only its operation gives.
  @Test(arguments: reads.flatMap { read in read.aliases.map { (read, $0) } })
  func aReadAliasRunsItsOperation(read: Read, alias: String) async throws {
    try await read.check(as: alias, in: Self.readCatalog("verb-read"))
  }

  /// Each verb alias of `add profile`, and the plural noun, writes the file of
  /// a new profile. An edit of an id that no profile has is refused.
  @Test(arguments: ["create profile", "new profile", "add profiles"])
  func anAddAliasWritesANewFile(operation: String) async throws {
    let catalog = try Self.catalog("verb-add")
    let text = ModelsGraphProfileCatalogTests.fileText

    let profile = try await Self.object(catalog, ["op": operation, "id": "new", "content": text])

    #expect(profile["id"] as? String == "new")
    #expect(try catalog.userText("new") == text)
  }

  /// Each verb alias of `edit profile`, and the plural noun, changes the file
  /// of a profile. An add of an id that the layer has is refused.
  @Test(arguments: ["update profile", "change profile", "edit profiles"])
  func anEditAliasChangesTheFile(operation: String) async throws {
    let catalog = try Self.catalog("verb-edit")
    let text = "description: changed\nstandard: [\(Self.model)]\n"

    let profile = try await Self.object(
      catalog, ["op": operation, "id": "custom", "content": text])

    #expect(profile["description"] as? String == "changed")
    #expect(try catalog.userText() == text)
  }

  /// Each verb alias of `remove profile`, and the plural noun, removes the
  /// file.
  @Test(arguments: ["delete profile", "rm profile", "del profile", "remove profiles"])
  func aRemoveAliasRemovesTheFile(operation: String) async throws {
    let catalog = try Self.catalog("verb-remove")

    let removal = try await Self.object(catalog, ["op": operation, "id": "custom"])

    #expect(removal["id"] as? String == "custom")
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

  /// Each parameter alias of the contract gives its value. The layer is not the
  /// layer of a call with no `layer`, thus an alias that is not read fails.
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
        "op": "add profile", id: "custom", layer: "project",
        content: ModelsGraphProfileCatalogTests.fileText,
      ])

    #expect(profile["id"] as? String == "custom")
    #expect(profile["layer"] as? String == "project")
    let shown = try await Self.object(catalog, ["op": "show profile", "id": "custom"])
    #expect(shown["content"] as? String == ModelsGraphProfileCatalogTests.fileText)
  }
}

import Foundation
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The conformance of the noun `profile` (TestudoApp D250, D251): the `models`
/// tool and the `models` endpoint have one shape, and each catalog operation
/// gives the answer of the field of the endpoint that does the same work.
@Suite struct ModelsConformanceTests {
  /// The folders and the endpoint of a test.
  private typealias Catalog = ModelsGraphProfileCatalogTests.Catalog

  /// The values of a profile with each key.
  private typealias FullProfile = ModelsGraphProfileCatalogTests.FullProfile

  /// The columns of the catalog contract that apply to a profile. A profile
  /// cannot be off, and it has no folder with other files.
  private static let columns: Set<GraphQLCatalogColumn> = [.layer, .diagnostics, .content]

  /// The names that only one side has.
  private static let oneSided: Set<GraphQLCatalogOneSidedName> = [
    GraphQLCatalogOneSidedName(
      "cwd", onlyIn: .endpoint,
      reason: "the endpoint has the scope of the server, and the tool uses the folder of its session")
  ]

  /// The fields of a reasoning effort.
  private static let effortFields =
    "reasoningEffort { levels defaultLevel hasOff sessionLevels }"

  /// The fields of a finding.
  private static let diagnosticFields = "code severity id path message"

  /// The fields of a profile that each answer of the tool with a profile has.
  private static let profileFields = """
    id layer { name } marketplaceId description selected active restartRequired downloadBytes \
    presentBytes state fit contextTokens targetMemory
    """

  /// The fields of a profile that `show profile` gives.
  private static let shownFields = """
    \(profileFields) path content models { \(ModelsToolTests.modelFields) \(effortFields) } \
    requiredBytes budgetBytes fitError \(effortFields) diagnostics { \(diagnosticFields) }
    """

  // MARK: - The shape

  /// The catalog check of Extras finds one problem, which is a decision of the
  /// contract: `deleteProfile` has its own arguments and its own type, thus it
  /// is its own field and not an alias of `removeProfile` (rule 3).
  @Test func theToolAndTheEndpointHaveTheShapeOfTheContract() async throws {
    let catalog = try Catalog("conformance")

    let problems = await GraphQLCatalogConformance.problems(
      tool: try ModelsToolTests.tool(over: catalog).operationTool, endpoint: catalog.graph,
      rules: ModelsGraph.rules, noun: ModelsNouns.profile, columns: Self.columns,
      oneSided: Self.oneSided)

    #expect(problems == ["The field Mutation.removeProfile has no alias deleteProfile."])
    #expect(catalog.graph.schema.contains("  deleteProfile("))
  }

  // MARK: - The answers

  /// Gives a value of the endpoint as the tool gives it: a null field is
  /// absent, and `layer` is the lower case name of the layer.
  ///
  /// - Parameter value: The value of the endpoint.
  /// - Returns: The value of the tool.
  private static func toolForm(_ value: Any) -> Any {
    if let rows = value as? [Any] {
      return rows.map(toolForm)
    }
    guard let object = value as? [String: Any] else {
      return value
    }
    var answer = object.filter { !($0.value is NSNull) }.mapValues(toolForm)
    if let layer = object["layer"] {
      let name = layer as? String ?? ModelsGraphProfileCatalogTests.layerName(object)
      answer["layer"] = name?.lowercased()
    }
    return answer
  }

  /// Checks that the answer of an operation is the answer of a field of the
  /// endpoint.
  ///
  /// - Parameters:
  ///   - answer: The answer of the tool.
  ///   - field: The root field.
  ///   - reply: The reply of the endpoint.
  private static func expectSame(_ answer: Any, as field: String, in reply: GraphQLReply) throws {
    try #require(reply.codes.isEmpty, "\(reply.text)")
    let expected = toolForm(try #require(reply.data?[field], "\(reply.text)"))
    #expect(answer as? NSObject == expected as? NSObject, "\(answer) \(expected)")
  }

  /// Makes a catalog with the user file of `custom`, and a file of the same id
  /// in the project layer of the session that needs a higher agent version.
  /// Thus the profile applies from the user layer, and it has one finding.
  ///
  /// - Parameter label: The label of the folders.
  /// - Returns: The catalog.
  private static func catalogWithFinding(_ label: String) throws -> Catalog {
    let catalog = try ModelsToolTests.catalog(label)
    try writeProfileFile(
      named: "custom", contents: "requires: 999.0.0\nstandard: [\(FullProfile.standard)]",
      in: catalog.fixture.sessionRoot(of: catalog.fixture.firstDirectory))
    return catalog
  }

  /// `list profiles` gives the rows of `profiles(cwd:)`.
  @Test func listProfilesGivesTheAnswerOfTheEndpoint() async throws {
    let catalog = try Self.catalogWithFinding("same-list")

    let rows = try await ModelsToolTests.list(catalog, ["op": "list profiles"])

    #expect(Set(rows.map { $0["id"] as? String }) == ["custom", "large", "medium", "small"])
    let reply = try await catalog.run(
      #"{ profiles(cwd: "\#(catalog.fixture.firstDirectory.path)") { \#(Self.profileFields) } }"#)
    try Self.expectSame(rows, as: "profiles", in: reply)
  }

  /// `show profile` gives the row of `profile(id:cwd:)`, with its file, its
  /// models and its findings.
  @Test(arguments: ["custom", "large"])
  func showProfileGivesTheAnswerOfTheEndpoint(id: String) async throws {
    let catalog = try Self.catalogWithFinding("same-show")

    let profile = try await ModelsToolTests.object(catalog, ["op": "show profile", "id": id])

    #expect(profile["id"] as? String == id)
    let reply = try await catalog.run(
      """
      { profile(id: "\(id)", cwd: "\(catalog.fixture.firstDirectory.path)") \
      { \(Self.shownFields) } }
      """)
    try Self.expectSame(profile, as: "profile", in: reply)
  }

  /// `list diagnostics` gives the findings of `diagnostics(cwd:)`.
  @Test func listDiagnosticsGivesTheAnswerOfTheEndpoint() async throws {
    let catalog = try Self.catalogWithFinding("same-diagnostics")

    let findings = try await ModelsToolTests.list(catalog, ["op": "list diagnostics"])

    #expect(findings.map { $0["code"] as? String } == ["REQUIRES_NEWER_VERSION"])
    let reply = try await catalog.run(
      """
      { diagnostics(cwd: "\(catalog.fixture.firstDirectory.path)") { \(Self.diagnosticFields) } }
      """)
    try Self.expectSame(findings, as: "diagnostics", in: reply)
  }

  /// `add profile` and `addProfile` with the same input give the same answer,
  /// and write the same file.
  @Test func addProfileGivesTheAnswerOfTheEndpoint() async throws {
    let toolCatalog = try Catalog("same-add-tool")
    let endpointCatalog = try Catalog("same-add-endpoint")

    let profile = try await ModelsToolTests.object(
      toolCatalog,
      [
        "op": "add profile", "id": "custom", "layer": "user",
        "description": FullProfile.description, "standard": [FullProfile.standard],
        "context": FullProfile.context,
      ])
    let reply = try await endpointCatalog.run(
      """
      mutation { addProfile(input: {id: "custom", layer: USER, \
      description: "\(FullProfile.description)", standard: ["\(FullProfile.standard)"], \
      context: \(FullProfile.context)}) { \(Self.profileFields) } }
      """)

    #expect(profile["description"] as? String == FullProfile.description)
    try Self.expectSame(profile, as: "addProfile", in: reply)
    #expect(try toolCatalog.userText() == endpointCatalog.userText())
  }

  /// `edit profile` and `updateProfile` with the same input give the same
  /// answer, and write the same file.
  @Test func editProfileGivesTheAnswerOfTheEndpoint() async throws {
    let toolCatalog = try ModelsToolTests.catalog("same-edit-tool")
    let endpointCatalog = try ModelsToolTests.catalog("same-edit-endpoint")

    let profile = try await ModelsToolTests.object(
      toolCatalog, ["op": "edit profile", "id": "custom", "description": FullProfile.description])
    let reply = try await endpointCatalog.run(
      """
      mutation { updateProfile(input: {id: "custom", \
      description: "\(FullProfile.description)"}) { \(Self.profileFields) } }
      """)

    #expect(profile["description"] as? String == FullProfile.description)
    try Self.expectSame(profile, as: "updateProfile", in: reply)
    #expect(try toolCatalog.userText() == endpointCatalog.userText())
  }

  /// `remove profile` and `removeProfile` with the same input give the same
  /// answer: the id, the layer, and the profile that applies after the remove.
  @Test func removeProfileGivesTheAnswerOfTheEndpoint() async throws {
    let toolCatalog = try ModelsToolTests.catalog("same-remove-tool")
    let endpointCatalog = try ModelsToolTests.catalog("same-remove-endpoint")
    _ = try await toolCatalog.addProjectProfile()
    let cwd = try await endpointCatalog.addProjectProfile()

    let removal = try await ModelsToolTests.object(
      toolCatalog, ["op": "remove profile", "id": "custom", "layer": "project"])
    let reply = try await endpointCatalog.run(
      """
      mutation { removeProfile(input: {id: "custom", layer: PROJECT, cwd: "\(cwd)"}) \
      { id layer profile { \(Self.profileFields) } } }
      """)

    #expect(removal["layer"] as? String == "project")
    #expect((removal["profile"] as? [String: Any])?["layer"] as? String == "user")
    try Self.expectSame(removal, as: "removeProfile", in: reply)
  }
}

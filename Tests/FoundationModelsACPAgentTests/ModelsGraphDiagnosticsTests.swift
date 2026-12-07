import Foundation
import Testing

@testable import FoundationModelsACPAgent

/// The findings of the profile files on the `models` endpoint (TestudoApp
/// D251): `Query.diagnostics` and `ModelProfile.diagnostics`, with the shared
/// `Diagnostic` type of Extras.
@Suite struct ModelsGraphDiagnosticsTests {
  private typealias Catalog = ModelsGraphProfileCatalogTests.Catalog

  /// The text of a profile file that needs a higher agent version than this
  /// agent.
  private static let futureText = "standard: [a/b]\nrequires: \"99.0.0\"\n"

  /// A byte that no UTF-8 text has.
  private static let notTextByte: UInt8 = 0xFF

  /// The selection of each field of a diagnostic.
  private static let selection = "{ code severity id path message }"

  /// Runs the `diagnostics` query.
  ///
  /// - Parameters:
  ///   - catalog: The folders and the endpoint.
  ///   - cwd: The working directory of the project layer, or `nil`.
  /// - Returns: The diagnostics.
  private static func diagnostics(_ catalog: Catalog, cwd: URL? = nil) async throws
    -> [[String: Any]]
  {
    let arguments = cwd.map { #"(cwd: "\#($0.path)")"# } ?? ""
    let reply = try await catalog.run("{ diagnostics\(arguments) { items \(selection) } }")
    return try #require(
      (reply.data?["diagnostics"] as? [String: Any])?["items"] as? [[String: Any]], "\(reply.text)")
  }

  /// Checks the one diagnostic of a user file of the profile `custom`. Its
  /// message must name the profile.
  ///
  /// - Parameters:
  ///   - catalog: The folders and the endpoint.
  ///   - code: The code that the diagnostic must have.
  ///   - words: The other names that the message must have, in quotes.
  private static func expectOneError(_ catalog: Catalog, code: String, naming words: [String] = [])
    async throws
  {
    let found = try await diagnostics(catalog)

    try #require(found.count == 1, "\(found)")
    #expect(found[0]["code"] as? String == code)
    #expect(found[0]["severity"] as? String == "ERROR")
    #expect(found[0]["id"] as? String == "custom")
    let path = try #require(found[0]["path"] as? String)
    #expect(
      try URL(fileURLWithPath: path).resolvingSymlinksInPath()
        == catalog.userFile().resolvingSymlinksInPath())
    let message = try #require(found[0]["message"] as? String)
    for word in ["custom"] + words {
      #expect(message.contains("\"\(word)\""), "\(message)")
    }
  }

  /// Writes a profile file that this agent cannot load to the project layer
  /// of the first directory of the fixture.
  ///
  /// - Parameters:
  ///   - name: The name of the profile.
  ///   - catalog: The folders and the endpoint.
  /// - Returns: The directory.
  private static func writeFutureProjectFile(named name: String, in catalog: Catalog) throws -> URL
  {
    let cwd = catalog.fixture.firstDirectory
    let layers = ProfileLayers(settingsFolders: catalog.fixture.store.settingsFolders)
    let profiles = try #require(layers.folder(of: .session(cwd)))
    try writeProfileFile(
      named: name, contents: futureText, in: profiles.deletingLastPathComponent())
    return cwd
  }

  /// Profile files that load give no finding.
  @Test func filesThatLoadGiveNoDiagnostic() async throws {
    let catalog = try Catalog("no-finding", userFile: ModelsGraphProfileCatalogTests.fileText)

    #expect(try await Self.diagnostics(catalog).isEmpty)
  }

  /// A file that needs a higher agent version gives `REQUIRES_NEWER_VERSION`.
  @Test func aFileThatNeedsAHigherAgentGivesRequiresNewerVersion() async throws {
    try await Self.expectOneError(
      Catalog("requires", userFile: Self.futureText), code: "REQUIRES_NEWER_VERSION")
  }

  /// A file that does not decode for an other cause than a wrong key or a
  /// wrong name gives `DECODE_FAILURE`: a text that is not YAML, a text that
  /// is not a mapping, a wrong value, and no `standard` key.
  @Test(arguments: [
    ModelsGraphProfileCatalogTests.brokenText, "- a/b", "standard: 1", "description: x",
  ])
  func aFileThatDoesNotDecodeGivesDecodeFailure(text: String) async throws {
    try await Self.expectOneError(Catalog("decode", userFile: text), code: "DECODE_FAILURE")
  }

  /// A file with an unknown key gives `UNKNOWN_KEY`, and the message names the
  /// key. A file with more faults gives one finding, for the first fault that
  /// stops the load: the unknown key is before the wrong name.
  @Test(arguments: ["slots: []\nstandard: [a/b]", "name: other\nslots: []\nstandard: 1"])
  func aFileWithAnUnknownKeyGivesUnknownKey(text: String) async throws {
    try await Self.expectOneError(
      Catalog("unknown-key", userFile: text), code: "UNKNOWN_KEY", naming: ["slots"])
  }

  /// A file whose `name` is not the name of the file gives `MISMATCHED_NAME`,
  /// and the message has the two names. A wrong value comes after it.
  @Test(arguments: ["name: other\nstandard: [a/b]", "name: other\nstandard: 1"])
  func aFileWithAnOtherNameGivesMismatchedName(text: String) async throws {
    try await Self.expectOneError(
      Catalog("other-name", userFile: text), code: "MISMATCHED_NAME", naming: ["other"])
  }

  /// A file that is not UTF-8 text gives `FAILED_READ`.
  @Test func aFileThatCannotBeReadGivesFailedRead() async throws {
    let catalog = try Catalog("read", userFile: ModelsGraphProfileCatalogTests.fileText)
    try Data([Self.notTextByte]).write(to: catalog.userFile())

    try await Self.expectOneError(catalog, code: "FAILED_READ")
  }

  /// Each finding of `profileNotes` is also in `diagnostics`, with the same
  /// id, path and text. `profileNotes` does not give the other findings.
  @Test func eachProfileNoteIsAlsoADiagnostic() async throws {
    let catalog = try Catalog("notes", userFile: Self.futureText)
    let userRoot = try catalog.fixture.userRoot
    try writeProfileFile(named: "future", contents: Self.futureText, in: userRoot)
    try writeProfileFile(
      named: "broken", contents: ModelsGraphProfileCatalogTests.brokenText, in: userRoot)

    let reply = try await catalog.run(
      "{ profileNotes { id: name path message: text } diagnostics { items { id path message } } }")

    let notes = try #require(reply.data?["profileNotes"] as? [[String: String]], "\(reply.text)")
    let found = try #require(
      (reply.data?["diagnostics"] as? [String: Any])?["items"] as? [[String: String]], "\(reply.text)")
    #expect(notes.map { $0["id"] } == ["custom", "future"])
    #expect(Set(notes).isSubset(of: found))
    #expect(Set(found).subtracting(notes).map { $0["id"] } == ["broken"])
  }

  /// `diagnostics(cwd:)` also gives the findings of the project layer.
  @Test func theDiagnosticsOfAWorkingDirectoryHaveTheProjectLayer() async throws {
    let catalog = try Catalog("project")
    let cwd = try Self.writeFutureProjectFile(named: "future", in: catalog)

    #expect(try await Self.diagnostics(catalog).isEmpty)
    #expect(try await Self.diagnostics(catalog, cwd: cwd).map { $0["id"] as? String } == ["future"])
  }

  /// A profile gives the findings of its id in each layer: the project file
  /// that this agent cannot load, whose marketplace profile applies. An other
  /// profile does not give them.
  @Test func aProfileGivesTheFindingsOfItsId() async throws {
    let catalog = try Catalog("item")
    let cwd = try Self.writeFutureProjectFile(named: "large", in: catalog)

    let reply = try await catalog.run(
      """
      { large: profile(id: "large", cwd: "\(cwd.path)") { layer { name } diagnostics { id code } } \
      small: profile(id: "small", cwd: "\(cwd.path)") { diagnostics { id code } } }
      """)

    let large = try reply.object("large")
    #expect(ModelsGraphProfileCatalogTests.layerName(large) == "MARKETPLACE")
    #expect(
      large["diagnostics"] as? [[String: String]]
        == [["id": "large", "code": "REQUIRES_NEWER_VERSION"]])
    #expect(try reply.object("small")["diagnostics"] as? [[String: String]] == [])
  }
}

import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The error codes of the profile mutations of the `models` endpoint: the
/// codes of the catalog contract (TestudoApp D251), and the codes of a working
/// directory that the contract does not cover.
@Suite struct ModelsGraphProfileErrorTests {
  private typealias Catalog = ModelsGraphProfileCatalogTests.Catalog

  /// The documents that change or remove a file of one profile, the alias
  /// `deleteProfile` included.
  ///
  /// - Parameter id: The id of the profile.
  /// - Returns: The documents.
  private static func changes(of id: String) -> [String] {
    [
      #"mutation { updateProfile(input: {id: "\#(id)", description: "x"}) { id } }"#,
      #"mutation { updateProfile(input: {id: "\#(id)", layer: USER, description: "x"}) { id } }"#,
      #"mutation { removeProfile(input: {id: "\#(id)"}) { id } }"#,
      #"mutation { removeProfile(input: {id: "\#(id)", layer: USER}) { id } }"#,
      #"mutation { deleteProfile(input: {id: "\#(id)", layer: USER}) { id } }"#,
    ]
  }

  /// A change of an id that no layer has gives `NOT_FOUND`.
  @Test(arguments: changes(of: "none"))
  func aChangeOfAnIdThatNoLayerHasIsNotFound(document: String) async throws {
    let reply = try await Catalog("error-not-found").run(document)

    #expect(reply.codes == ["NOT_FOUND"], "\(reply.text)")
  }

  /// A change of a user file that only a project layer has gives `NOT_FOUND`,
  /// because the project layer is writable.
  @Test func aChangeInALayerThatDoesNotHaveTheFileIsNotFound() async throws {
    let catalog = try Catalog("error-other-layer")
    let cwd = try await catalog.addProjectProfile()

    let reply = try await catalog.run(
      #"mutation { removeProfile(input: {id: "custom", layer: USER, cwd: "\#(cwd)"}) { id } }"#)

    #expect(reply.codes == ["NOT_FOUND"], "\(reply.text)")
  }

  /// A change of an id that only the marketplace layer has gives
  /// `PROFILE_READ_ONLY`.
  @Test(arguments: changes(of: "large"))
  func aChangeOfAnIdThatOnlyTheMarketplaceHasIsReadOnly(document: String) async throws {
    let reply = try await Catalog("error-read-only").run(document)

    #expect(reply.codes == ["PROFILE_READ_ONLY"], "\(reply.text)")
  }

  /// A write to the marketplace layer gives `PROFILE_READ_ONLY`, also when a
  /// writable layer has the id.
  @Test(arguments: [
    #"mutation { addProfile(input: {id: "new", layer: MARKETPLACE, standard: ["a/b"]}) { id } }"#,
    #"mutation { updateProfile(input: {id: "custom", layer: MARKETPLACE, description: "x"}) { id } }"#,
    #"mutation { removeProfile(input: {id: "custom", layer: MARKETPLACE}) { id } }"#,
    #"mutation { deleteProfile(input: {id: "custom", layer: MARKETPLACE}) { id } }"#,
  ])
  func aWriteToTheMarketplaceLayerIsReadOnly(document: String) async throws {
    let catalog = try Catalog(
      "error-marketplace", userFile: ModelsGraphProfileCatalogTests.fileText)

    let reply = try await catalog.run(document)

    #expect(reply.codes == ["PROFILE_READ_ONLY"], "\(reply.text)")
    #expect(try catalog.userText() == ModelsGraphProfileCatalogTests.fileText)
  }

  /// An id that is not a plain file name gives `INVALID_PROFILE`.
  @Test(
    arguments: changes(of: "../custom") + [
      #"mutation { addProfile(input: {id: "../custom", standard: ["a/b"]}) { id } }"#,
      #"mutation { saveProfile(name: "../custom", profile: {standard: ["a/b"]}, layer: USER) { id } }"#,
    ])
  func anIdThatIsNotAFileNameIsInvalid(document: String) async throws {
    let reply = try await Catalog("error-name").run(document)

    #expect(reply.codes == ["INVALID_PROFILE"], "\(reply.text)")
  }

  /// The codes of a working directory stay, because the contract has no code
  /// for them.
  @Test(arguments: [
    (#"mutation { removeProfile(input: {id: "custom", layer: PROJECT}) { id } }"#, "MISSING_CWD"),
    (#"mutation { removeProfile(input: {id: "custom", cwd: "relative"}) { id } }"#, "INVALID_CWD"),
    (#"{ diagnostics(cwd: "relative") { items { code } } }"#, "INVALID_CWD"),
  ])
  func aWorkingDirectoryThatIsNotUsableKeepsItsCode(document: String, code: String) async throws {
    let reply = try await Catalog("error-cwd").run(document)

    #expect(reply.codes == [code], "\(reply.text)")
  }

  /// `NO_LEVEL` stays for a layer with no folder.
  @Test func aLayerWithNoFolderKeepsItsCode() throws {
    let error = try #require(
      ModelsGraphError.knownCode(of: ProfileStoreError.noLayer(.user)) as? any CodedError)

    #expect(error.code == "NO_LEVEL")
  }
}

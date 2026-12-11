import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The files that the rule gate reads from the arguments of a call (``RuleFileArguments``): each
/// path as the call writes it and with each symbolic link resolved, and each file of a patch.
///
/// The session folder of each test has the folder `vault/sub`, and the links `link -> vault`,
/// `outer/middle -> ../vault/sub`, `dangling -> vault/absent` and the loop `loop -> loop`.
@Suite struct RuleFileArgumentsTests {
  /// A path of the session folder, and the path that it goes to, both relative to the folder.
  struct Case: Sendable, CustomTestStringConvertible {
    /// The path that the call writes.
    let written: String

    /// The path that the system opens.
    let real: String

    /// The name of the case.
    var testDescription: String { written }
  }

  /// A relative path, a link in a parent, a link in the middle, a `..` after a link, a new file
  /// below a link, and a link to a file that is not there.
  static let cases = [
    Case(written: "vault/file", real: "vault/file"),
    Case(written: "link/file", real: "vault/file"),
    Case(written: "link/sub/file", real: "vault/sub/file"),
    Case(written: "outer/middle/file", real: "vault/sub/file"),
    Case(written: "outer/middle/../file", real: "vault/file"),
    Case(written: "link/new/deeper/file", real: "vault/new/deeper/file"),
    Case(written: "dangling", real: "vault/absent"),
  ]

  /// Each relative path comes as it is written, made absolute, and resolved.
  @Test(arguments: cases)
  func aPathComesWrittenAndResolved(path: Case) throws {
    let folder = try Self.makeFolder()

    let paths = try Self.addedPaths(#"{"path":"\#(path.written)"}"#, in: folder)

    #expect(paths.contains("\(folder.path)/\(path.written)"), "\(paths)")
    #expect(paths.contains("\(folder.path)/\(path.real)"), "\(paths)")
  }

  /// An absolute path through a link comes resolved too.
  @Test func anAbsolutePathComesResolved() throws {
    let folder = try Self.makeFolder()

    let paths = try Self.addedPaths(#"{"path":"\#(folder.path)/link/file"}"#, in: folder)

    #expect(paths == ["\(folder.path)/link/file", "\(folder.path)/vault/file"])
  }

  /// The path of an input object of a GraphQL field is read at its depth.
  @Test func aNestedPathComesResolved() throws {
    let folder = try Self.makeFolder()

    let paths = try Self.addedPaths(#"{"input":{"folders":["link"]}}"#, in: folder)

    #expect(paths.contains("\(folder.path)/vault"), "\(paths)")
  }

  /// A patch gives the file of each of its headers.
  @Test func aPatchGivesEachOfItsFiles() throws {
    let folder = try Self.makeFolder()
    let patch =
      "*** Begin Patch\\r\\n*** Add File: link/added\\n+text\\n*** Update File: updated\\n"
      + "  *** Move to: link/moved  \\n*** Delete File: link/deleted\\r*** End Patch"

    let paths = try Self.addedPaths(#"{"patch":"\#(patch)"}"#, in: folder)

    for file in ["vault/added", "updated", "vault/moved", "vault/deleted"] {
      #expect(paths.contains("\(folder.path)/\(file)"), "\(paths)")
    }
  }

  /// A file call names a file with `id`, `to` and `from` too.
  @Test(arguments: ["id", "to", "from"])
  func aFileCallNamesAFileByItsItemKeys(key: String) throws {
    let folder = try Self.makeFolder()

    let paths = try Self.addedPaths(#"{"\#(key)":"link/file"}"#, in: folder)

    #expect(paths.contains("\(folder.path)/vault/file"), "\(paths)")
  }

  /// A call that is no file call keeps its arguments when only such a key is there, and a call
  /// that names no file keeps them too.
  @Test(arguments: [#"{"id":"link/file"}"#, #"{"to":"link"}"#, #"{"content":"link/file"}"#])
  func argumentsThatNameNoFileStay(arguments: String) throws {
    let folder = try Self.makeFolder()

    let reading = RuleFileArguments.reading(of: arguments, isFileCall: false, in: folder)

    #expect(reading == .init(argumentsJSON: arguments, isUnreadable: false))
  }

  /// Arguments of a file call whose files cannot be read: a link loop, a patch that is no text,
  /// a patch with no header, a header with no path, and text that is no JSON.
  @Test(arguments: [
    #"{"path":"loop/file"}"#,
    #"{"patch":["*** Delete File: link/file"]}"#,
    #"{"patch":"delete link/file"}"#,
    #"{"patch":"*** Begin Patch\n*** Delete File:\n*** End Patch"}"#,
    "no JSON",
  ])
  func filesThatCannotBeReadAreUnreadable(arguments: String) throws {
    let folder = try Self.makeFolder()

    let reading = RuleFileArguments.reading(of: arguments, isFileCall: true, in: folder)

    #expect(reading.isUnreadable)
    #expect(reading.argumentsJSON == "\(arguments) \(RuleFileArguments.unreadableText)")
  }

  /// A value that the caller gives under the key of the added files stays.
  @Test func aCallerValueOfTheAddedKeyStays() throws {
    let folder = try Self.makeFolder()

    let reading = RuleFileArguments.reading(
      of: #"{"path":"link","resolvedFiles":"kept-value"}"#, isFileCall: true, in: folder)

    #expect(reading.argumentsJSON.contains("kept-value"), "\(reading.argumentsJSON)")
  }

  /// The files that the reading of a file call adds to `arguments`.
  private static func addedPaths(_ arguments: String, in folder: URL) throws -> [String] {
    let reading = RuleFileArguments.reading(of: arguments, isFileCall: true, in: folder)
    let object = try JSONSerialization.jsonObject(with: Data(reading.argumentsJSON.utf8))
    let added = (object as? [String: Any])?[RuleFileArguments.filesKey]
    return try #require(added as? [String], "\(reading.argumentsJSON)")
  }

  /// Makes the session folder of the tests, at its real path.
  private static func makeFolder() throws -> URL {
    let made = makeResolvedDirectory(label: "RuleFileArgumentsTests")
    let folder = URL(
      filePath: try #require(RuleFileArguments.resolvedPath(of: made.path)),
      directoryHint: .isDirectory)
    let files = FileManager.default
    for name in ["vault/sub", "outer"] {
      try files.createDirectory(
        at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
    }
    for (link, target) in [
      ("link", "vault"), ("outer/middle", "../vault/sub"), ("dangling", "vault/absent"),
      ("loop", "loop"),
    ] {
      try files.createSymbolicLink(
        atPath: folder.appendingPathComponent(link).path, withDestinationPath: target)
    }
    return folder
  }
}

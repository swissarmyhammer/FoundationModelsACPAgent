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

    let reading = RuleFileArguments.reading(
      of: arguments, isFileTool: false, isUnresolved: false, in: folder)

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

    let reading = RuleFileArguments.reading(
      of: arguments, isFileTool: true, isUnresolved: false, in: folder)

    #expect(reading.isUnreadable)
    #expect(reading.argumentsJSON == "\(arguments) \(RuleFileArguments.unreadableText)")
  }

  /// A value that the caller gives under the key of the added files stays.
  @Test func aCallerValueOfTheAddedKeyStays() throws {
    let folder = try Self.makeFolder()

    let reading = RuleFileArguments.reading(
      of: #"{"path":"link","resolvedFiles":"kept-value"}"#, isFileTool: true,
      isUnresolved: false, in: folder)

    #expect(reading.argumentsJSON.contains("kept-value"), "\(reading.argumentsJSON)")
  }

  /// A call that is not resolved names a file under any key, for example the keys of a tool of
  /// an MCP server.
  @Test(arguments: [
    "source", "destination", "src", "dest", "target", "uri", "old_path", "new_path", "filePaths",
    "directories", "file_path_list", "text",
  ])
  func anUnresolvedCallGivesEachString(key: String) throws {
    let folder = try Self.makeFolder()

    let paths = try Self.addedPaths(
      #"{"\#(key)":["link/file"]}"#, in: folder, isFileTool: false, isUnresolved: true)

    #expect(paths.contains("\(folder.path)/vault/file"), "\(paths)")
  }

  /// A call that is not resolved gets no added file for a string that is written as it resolves.
  @Test func anUnresolvedCallKeepsStringsThatResolveAsWritten() throws {
    let folder = try Self.makeFolder()
    let arguments = #"{"message":"hello","source":"vault/file"}"#

    let reading = RuleFileArguments.reading(
      of: arguments, isFileTool: false, isUnresolved: true, in: folder)

    #expect(reading == .init(argumentsJSON: arguments, isUnreadable: false))
  }

  /// A call that is not resolved names a file in a header of a patch and in a key too.
  @Test(arguments: [
    #"{"patch":"*** Begin Patch\n*** Update File: link/file\n*** End Patch"}"#,
    #"{"files":{"link/file":"text"}}"#,
  ])
  func anUnresolvedCallReadsPatchHeadersAndKeys(arguments: String) throws {
    let folder = try Self.makeFolder()

    let paths = try Self.addedPaths(arguments, in: folder, isFileTool: false, isUnresolved: true)

    #expect(paths.contains("\(folder.path)/vault/file"), "\(paths)")
  }

  /// A session folder behind a link makes no path of each string: only a link below the session
  /// folder counts.
  @Test func aSessionFolderBehindALinkAddsNoPathForAnOrdinaryString() throws {
    let folder = try Self.makeFolder()
    let linked = folder.appendingPathComponent("link", isDirectory: true)
    let arguments = #"{"message":"hello","name":"sub"}"#

    let reading = RuleFileArguments.reading(
      of: arguments, isFileTool: false, isUnresolved: true, in: linked)

    #expect(reading == .init(argumentsJSON: arguments, isUnreadable: false))
  }

  /// The folder of a call (`cwd`), for example the folder of a new session, comes resolved.
  @Test(arguments: ["cwd", "workingDirectory"])
  func theFolderOfACallComesResolved(key: String) throws {
    let folder = try Self.makeFolder()

    let paths = try Self.addedPaths(
      #"{"input":{"\#(key)":"link"}}"#, in: folder, isFileTool: false, isUnresolved: false)

    #expect(paths.contains("\(folder.path)/vault"), "\(paths)")
  }

  /// Outside the files tool, `patch` is an ordinary value: it makes no call unreadable.
  @Test(arguments: [
    #"{"patch":{"spec":{"replicas":2}}}"#,
    #"{"patch":"--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b\n"}"#,
    #"{"major":1,"patch":3}"#,
  ], [true, false])
  func aPatchOfAnotherToolIsReadable(arguments: String, isUnresolved: Bool) throws {
    let folder = try Self.makeFolder()

    let reading = RuleFileArguments.reading(
      of: arguments, isFileTool: false, isUnresolved: isUnresolved, in: folder)

    #expect(!reading.isUnreadable, "\(reading.argumentsJSON)")
  }

  /// A string that is too long to be a path, for example a list of mail recipients, makes no
  /// call of another tool unreadable, and no `to` or `from` of the files tool, which are the
  /// texts of an edit there.
  @Test(arguments: ["to", "from", "path"], [true, false])
  func aStringTooLongForAPathIsReadable(key: String, isUnresolved: Bool) throws {
    let folder = try Self.makeFolder()
    let arguments = #"{"\#(key)":"\#(String(repeating: "a@example.com,", count: 40))"}"#

    let reading = RuleFileArguments.reading(
      of: arguments, isFileTool: key != "path", isUnresolved: isUnresolved, in: folder)
    let other = RuleFileArguments.reading(
      of: arguments, isFileTool: false, isUnresolved: isUnresolved, in: folder)

    #expect(!reading.isUnreadable, "\(reading.argumentsJSON)")
    #expect(!other.isUnreadable, "\(other.argumentsJSON)")
  }

  /// A file argument of the files tool that is too long stays unreadable.
  @Test func aPathOfTheFilesToolTooLongIsUnreadable() throws {
    let folder = try Self.makeFolder()

    let reading = RuleFileArguments.reading(
      of: #"{"path":"\#(String(repeating: "a", count: 600))"}"#, isFileTool: true,
      isUnresolved: false, in: folder)

    #expect(reading.isUnreadable)
  }

  /// The resolved path has the names as the disk holds them: not the letter case of the call, and
  /// not the folder of the data volume.
  @Test(arguments: ["VAULT/file", "Link/file", "VAULT/new"])
  func theResolvedPathHasTheNamesOfTheDisk(written: String) throws {
    let folder = try Self.makeFolder()
    FileManager.default.createFile(
      atPath: folder.appendingPathComponent("vault/file").path, contents: nil)
    let real = written.hasSuffix("new") ? "vault/new" : "vault/file"

    let relative = RuleFileArguments.resolvedPath(of: "\(folder.path)/\(written)")
    let throughDataVolume = RuleFileArguments.resolvedPath(
      of: "/System/Volumes/Data\(folder.path)/\(written)")

    #expect(relative == "\(folder.path)/\(real)")
    #expect(throughDataVolume == "\(folder.path)/\(real)")
  }

  /// The files that the reading of a call adds to `arguments`.
  private static func addedPaths(
    _ arguments: String, in folder: URL, isFileTool: Bool = true, isUnresolved: Bool = false
  ) throws -> [String] {
    let reading = RuleFileArguments.reading(
      of: arguments, isFileTool: isFileTool, isUnresolved: isUnresolved, in: folder)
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

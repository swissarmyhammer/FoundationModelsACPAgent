import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

/// The shared helpers of the tests of the `git` group of a registry: a
/// temporary git repository with one commit or with a detached HEAD, and the
/// reads of the `status`, `changes` and `diff` fields of the group. The git
/// capability is a GraphQL group only (Multitool step 5): it has no verb of
/// `runCode`. `SkillsMarketplaceTests` also makes its local marketplace
/// repository with these helpers.
enum GitVerbSupport {
  /// The name of the group of the git capability.
  static let groupName = "git"

  /// The name of the Swift source file that the second commit of a
  /// detached-HEAD repository adds.
  static let sourceFileName = "Greeting.swift"

  /// The git executable that makes the temporary repository.
  private static let gitExecutablePath = "/usr/bin/git"

  /// The name of the one file that the first commit adds.
  private static let trackedFileName = "tracked.txt"

  /// The text of the file that the first commit adds.
  private static let trackedFileText = "tracked\n"

  /// The text of the Swift source file that the second commit of a
  /// detached-HEAD repository adds: one function.
  private static let sourceFileText = """
    func greeting() -> String {
        "hello"
    }

    """

  /// The comment line that ``appendCommentLine(in:)`` adds at the end of
  /// the Swift source file.
  private static let appendedCommentLine =
    "// The comment line that the test adds at the end of the file.\n"

  /// The configuration of each git command: an author, and no signature,
  /// so the commit does not read the configuration of the machine.
  private static let commitConfiguration = [
    "-c", "user.name=GitVerbSupport", "-c", "user.email=git-verb-support@example.invalid",
    "-c", "commit.gpgsign=false",
  ]

  /// The environment additions that keep the global and the system git
  /// configuration of the machine out of each git command.
  private static let isolatedConfiguration = [
    "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
  ]

  /// The changes of a `diff` read: the kind of each entity and its file.
  struct DiffChange: Equatable {
    /// The kind of the entity, or `lines` for changed lines that no
    /// entity holds.
    let entityType: String

    /// The path of the file that holds the entity, relative to the root.
    let filePath: String
  }

  /// Makes a git repository in `directory` with one commit on `branch`.
  ///
  /// - Parameters:
  ///   - directory: The directory that becomes the work tree. It must
  ///     exist.
  ///   - branch: The name of the branch of the first commit.
  /// - Throws: Whatever the file write or a git command throws, and an
  ///   expectation failure when a git command exits with an error.
  static func makeRepository(in directory: URL, branch: String) async throws {
    try await runGit(["init", "--quiet", "--initial-branch=\(branch)"], in: directory)
    try await commitFile(
      named: trackedFileName, text: trackedFileText, message: "the first commit", in: directory)
  }

  /// Makes a git repository in `directory` with two commits on `branch`,
  /// and then detaches HEAD at the second commit. The second commit adds
  /// the Swift source file ``sourceFileName``.
  ///
  /// - Parameters:
  ///   - directory: The directory that becomes the work tree. It must
  ///     exist.
  ///   - branch: The name of the branch of the two commits.
  /// - Throws: Whatever the file write or a git command throws, and an
  ///   expectation failure when a git command exits with an error.
  static func makeDetachedRepository(in directory: URL, branch: String) async throws {
    try await makeRepository(in: directory, branch: branch)
    try await commitFile(
      named: sourceFileName, text: sourceFileText, message: "the second commit", in: directory)
    try await runGit(["checkout", "--quiet", "--detach", "HEAD"], in: directory)
  }

  /// Adds a comment line at the end of the Swift source file
  /// ``sourceFileName`` in the work tree `directory`, and does not stage
  /// the change.
  ///
  /// - Parameter directory: The work tree of a repository that
  ///   ``makeDetachedRepository(in:branch:)`` made.
  /// - Throws: Whatever the file write throws.
  static func appendCommentLine(in directory: URL) throws {
    try (sourceFileText + appendedCommentLine).write(
      to: directory.appendingPathComponent(sourceFileName), atomically: true, encoding: .utf8)
  }

  /// Runs one query on the endpoint of the `git` group of `registry`. The
  /// group reads only, so the query needs no viewer.
  ///
  /// - Parameters:
  ///   - document: The query, in the names of the `git` endpoint.
  ///   - registry: The built registry that holds the group.
  /// - Returns: The reply.
  /// - Throws: A failed requirement when the registry has no `git` group,
  ///   and whatever the run or the parse throws.
  static func read(_ document: String, in registry: MultiTool.Registry) async throws -> GraphQLReply {
    let group = try #require(registry.graphQLGroups.first { $0.name == groupName })
    return try GraphQLReply(
      try await group.endpoint(nil).execute(
        query: document, variables: [:], operationName: nil, viewer: nil))
  }

  /// Reads the branch of the working tree (`status { branch { name } }`).
  ///
  /// - Parameter registry: The built registry that holds the group.
  /// - Returns: The reply, with the branch name at `status.branch.name`.
  /// - Throws: Whatever ``read(_:in:)`` throws.
  static func status(in registry: MultiTool.Registry) async throws -> GraphQLReply {
    try await read("{ status { branch { name } } }", in: registry)
  }

  /// Reads the cursor of the change feed (`cursor`). A group that has no folder
  /// watcher answers `NO_CHANGE_FEED` to it.
  ///
  /// - Parameter registry: The built registry that holds the group.
  /// - Returns: The reply, with the cursor at `cursor`.
  /// - Throws: Whatever ``read(_:in:)`` throws.
  static func cursor(in registry: MultiTool.Registry) async throws -> GraphQLReply {
    try await read("{ cursor }", in: registry)
  }

  /// Reads the changes of a branch (`changes`): the branch and the path of
  /// each changed file.
  ///
  /// - Parameters:
  ///   - registry: The built registry that holds the group.
  ///   - range: The git range, or `nil` for the changes of the branch.
  /// - Returns: The reply, with the branch at `changes.branch` and the
  ///   paths at `changes.files.items`.
  /// - Throws: Whatever ``read(_:in:)`` throws.
  static func changes(in registry: MultiTool.Registry, range: String?) async throws -> GraphQLReply {
    let arguments = range.map { #"(range: "\#($0)")"# } ?? ""
    return try await read("{ changes\(arguments) { branch files { items { path } } } }", in: registry)
  }

  /// The branch of a reply of ``changes(in:range:)``.
  ///
  /// - Parameter reply: The reply.
  /// - Returns: The branch, or `nil` when the reply has none.
  static func branch(ofChanges reply: GraphQLReply) -> String? {
    (reply.data?["changes"] as? [String: Any])?["branch"] as? String
  }

  /// The paths of the files of a reply of ``changes(in:range:)``.
  ///
  /// - Parameter reply: The reply.
  /// - Returns: The paths, or `nil` when the reply has no page.
  static func files(ofChanges reply: GraphQLReply) -> [String]? {
    let changes = reply.data?["changes"] as? [String: Any]
    let items = (changes?["files"] as? [String: Any])?["items"] as? [[String: Any]]
    return items?.compactMap { $0["path"] as? String }
  }

  /// Reads the semantic diff of one file in the file mode (`diff(left:right:)`).
  ///
  /// - Parameters:
  ///   - registry: The built registry that holds the group.
  ///   - left: The old side: a path, or `path@ref`.
  ///   - right: The new side: a path, or `path@ref`.
  /// - Returns: The reply, with the changes at `diff.changes.items`.
  /// - Throws: Whatever ``read(_:in:)`` throws.
  static func diff(in registry: MultiTool.Registry, left: String, right: String) async throws
    -> GraphQLReply
  {
    try await read(
      #"{ diff(left: "\#(left)", right: "\#(right)") { changes { items { entityType filePath } } } }"#,
      in: registry)
  }

  /// The changes of a reply of ``diff(in:left:right:)``.
  ///
  /// - Parameter reply: The reply.
  /// - Returns: The changes, or `nil` when the reply has no page.
  static func changes(ofDiff reply: GraphQLReply) -> [DiffChange]? {
    let diff = reply.data?["diff"] as? [String: Any]
    let items = (diff?["changes"] as? [String: Any])?["items"] as? [[String: Any]]
    return items?.compactMap { item in
      guard let entityType = item["entityType"] as? String,
        let filePath = item["filePath"] as? String
      else {
        return nil
      }
      return DiffChange(entityType: entityType, filePath: filePath)
    }
  }

  /// Writes `text` to the file `name` in `directory`, stages it, and
  /// commits it with `message`. The call makes each folder of `name` that
  /// is not there.
  ///
  /// - Parameters:
  ///   - name: The path of the file, relative to the work tree.
  ///   - text: The text of the file.
  ///   - message: The message of the commit.
  ///   - directory: The work tree of the repository.
  /// - Throws: Whatever the folder creation, the file write or a git
  ///   command throws, and an expectation failure when a git command exits
  ///   with an error.
  static func commitFile(named name: String, text: String, message: String, in directory: URL)
    async throws
  {
    let file = directory.appendingPathComponent(name, isDirectory: false)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: file, atomically: true, encoding: .utf8)
    try await runGit(["add", name], in: directory)
    try await runGit(
      commitConfiguration + ["commit", "--quiet", "--no-verify", "-m", message], in: directory)
  }

  /// Runs one git command in `directory` with the author of
  /// ``commitConfiguration``, and gives its standard output with no
  /// trailing newline. A test reads a ref or writes a commit with it.
  ///
  /// - Parameters:
  ///   - arguments: The arguments of the command, after the configuration.
  ///   - directory: The working directory of the command.
  /// - Returns: The standard output of the command, trimmed.
  /// - Throws: Whatever the process start throws, and an expectation
  ///   failure when the command exits with an error.
  static func gitOutput(_ arguments: [String], in directory: URL) async throws -> String {
    try await runGit(commitConfiguration + arguments, in: directory).trimmingCharacters(in: .newlines)
  }

  /// Runs one git command in `directory`, waits for it to end, and gives
  /// its standard output.
  ///
  /// - Parameters:
  ///   - arguments: The arguments of the command.
  ///   - directory: The working directory of the command.
  /// - Returns: The standard output of the command.
  /// - Throws: Whatever the process start throws, an expectation
  ///   failure when the command exits with an error, or
  ///   ``ConditionWaitCancelled`` when the test is cancelled first.
  @discardableResult
  private static func runGit(_ arguments: [String], in directory: URL) async throws -> String {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: gitExecutablePath)
    process.arguments = arguments
    process.currentDirectoryURL = directory
    process.standardOutput = output
    process.standardInput = FileHandle.nullDevice
    process.environment = ProcessInfo.processInfo.environment.merging(isolatedConfiguration) {
      _, isolated in isolated
    }
    let capture = ProcessOutputCapture(watching: process, readingOutputOf: output)
    defer { capture.stop() }
    do {
      try process.run()
    } catch {
      throw SpawnFailure(error)
    }
    let data = try await capture.output()
    try #require(process.terminationStatus == 0, "git \(arguments) exited with an error")
    return String(decoding: data, as: UTF8.self)
  }
}

import Darwin
import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// Only the user can read the shell output, its folder, and the log of an earlier version
/// (``ShellStorePermissions``). Multitool writes the output of each command to its own files in
/// `<store>/output/`.
///
/// Each folder is a temporary one of the test.
@Suite struct ShellStorePermissionsTests {
  // MARK: - Fixtures

  /// The mode of a folder that each user can open.
  private static let openFolderMode: mode_t = 0o755

  /// The mode of a file that each user can read.
  private static let openFileMode: mode_t = 0o644

  /// The text that the command of the tests writes to its output.
  private static let secret = "shell-output-secret"

  /// Makes a temporary folder with ``openFolderMode``.
  ///
  /// - Parameter name: The role of the folder.
  /// - Returns: The folder.
  private static func makeFolder(_ name: String) -> URL {
    let folder = makeResolvedDirectory(label: "ShellStorePermissionsTests-\(name)")
    chmod(folder.path, openFolderMode)
    return folder
  }

  /// Writes a file with ``openFileMode``.
  ///
  /// - Parameters:
  ///   - path: The path of the file in `folder`. The call makes the folders above the file.
  ///   - folder: The folder.
  /// - Returns: The file.
  /// - Throws: Whatever the write throws.
  @discardableResult
  private static func writeFile(_ path: String, in folder: URL) throws -> URL {
    let file = folder.appendingPathComponent(path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("old".utf8).write(to: file)
    try #require(chmod(file.path, openFileMode) == 0)
    return file
  }

  /// The permission bits of an item. A symbolic link gives the bits of the link.
  ///
  /// - Parameter item: The item.
  /// - Returns: The bits.
  /// - Throws: When the item does not read.
  private static func mode(of item: URL) throws -> mode_t {
    var status = stat()
    try #require(lstat(item.path, &status) == 0, "no item at \(item.path)")
    return status.st_mode & ~S_IFMT
  }

  /// The permission bits of each item in a folder, by the path in the folder.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The bits.
  /// - Throws: When an item does not read.
  private static func modes(in folder: URL) throws -> [String: mode_t] {
    try FileManager.default.subpathsOfDirectory(atPath: folder.path).reduce(into: [:]) {
      $0[$1] = try mode(of: folder.appendingPathComponent($1))
    }
  }

  /// Runs one command through the tool catalog of a session, so the store opens and gets output.
  ///
  /// - Parameter storeDirectory: The folder of `tools.shell.storeDirectory`, or `nil` for the
  ///   default store in the temporary home of the session.
  /// - Returns: The folder of the store.
  /// - Throws: Whatever the build of the catalog or the command throws.
  private static func runCommand(storeDirectory: URL?) async throws -> URL {
    var configuration = AgentConfiguration.withoutMarketplaces
    configuration.tools.codeContext = .disabled
    configuration.tools.shell = .enabled(ShellToolOptions(storeDirectory: storeDirectory))
    let root = makeFolder("root")
    let context = try await CatalogRegistryFixture.makeContext(
      workingDirectory: root, configuration: configuration)
    let registry = try await FoundationModelsACPAgent.ToolCatalog.makeRegistry(context: context)
      .registry
    _ = try await ShellVerbSupport.invokeExecute(
      in: registry, command: "printf \(secret)", workingDirectory: root)
    let folder =
      storeDirectory ?? context.settingsFolders.home.shellStoreDirectory(of: root)
    try #require(try outputFiles(in: folder).contains { file in
      (try? String(contentsOf: file, encoding: .utf8))?.contains(secret) == true
    })
    return folder
  }

  /// Each regular file below the `output` folder of a store.
  ///
  /// - Parameter folder: The store folder.
  /// - Returns: The files.
  /// - Throws: When the folder does not read.
  private static func outputFiles(in folder: URL) throws -> [URL] {
    let output = folder.appendingPathComponent(ShellStorePermissions.outputName)
    return try FileManager.default.subpathsOfDirectory(atPath: output.path)
      .map { output.appendingPathComponent($0) }
      .filter { item in
        var status = stat()
        return lstat(item.path, &status) == 0 && status.st_mode & S_IFMT == S_IFREG
      }
  }

  /// Opens the store of a folder of the agent, and gives its lease back.
  ///
  /// - Parameters:
  ///   - folder: The folder.
  ///   - owner: Whose folder it is.
  /// - Throws: Whatever the store throws.
  private static func openStore(
    in folder: URL, owner: ShellStorePermissions.FolderOwner = .agent
  ) async throws {
    let lease = try await ShellStores.shared.acquire(directory: folder, owner: owner)
    await lease.release()
  }

  // MARK: - The folder of the agent

  /// The default store of a session, after a command: only the user can open the folder and the
  /// output folder, and read each output file.
  @Test func theDefaultStoreIsForTheUserOnly() async throws {
    let folder = try await Self.runCommand(storeDirectory: nil)

    #expect(try Self.mode(of: folder) == 0o700)
    #expect(try Self.mode(of: folder.appendingPathComponent(ShellStorePermissions.outputName)) == 0o700)
    #expect(try Self.mode(of: folder.appendingPathComponent(".gitignore")) == 0o600)
    #expect(try Self.modes(in: folder).allSatisfy { $0.value == 0o700 || $0.value == 0o600 })
    #expect(try !Self.outputFiles(in: folder).isEmpty)
  }

  /// The folder has its mode before the store opens, and an output folder that is there gets its
  /// mode too, so the output of a new command never has a moment when other users can read it.
  /// The agent makes no log.
  @Test func theFolderAndTheOutputHaveTheirModesBeforeTheStoreOpens() async throws {
    let parent = Self.makeFolder("new")
    let folder = parent.appendingPathComponent("projects/key/shell")

    ShellStorePermissions(directory: folder, owner: .agent).prepare()

    #expect(try Self.mode(of: folder) == 0o700)
    #expect(try Self.modes(in: folder).isEmpty)

    let output = folder.appendingPathComponent(ShellStorePermissions.outputName)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
    try #require(chmod(output.path, Self.openFolderMode) == 0)
    ShellStorePermissions(directory: folder, owner: .agent).prepare()

    #expect(try Self.mode(of: output) == 0o700)
  }

  /// A store that an older agent made gets the correct modes when the agent opens it, and keeps
  /// its log.
  @Test func aStoreThatIsThereGetsTheModes() async throws {
    let folder = Self.makeFolder("old")
    let log = try Self.writeFile("log", in: folder)
    try Self.writeFile("processes/note.txt", in: folder)

    try await Self.openStore(in: folder)

    #expect(try Self.mode(of: folder) == 0o700)
    #expect(
      try Self.modes(in: folder) == [
        "log": 0o600, ".gitignore": 0o600, "processes": 0o700, "processes/note.txt": 0o600,
      ])
    #expect(try String(contentsOf: log, encoding: .utf8) == "old")
  }

  /// The target of a symbolic link in the folder keeps its mode: a file, and a folder with a file.
  @Test func aSymbolicLinkIsNotFollowed() async throws {
    let target = Self.makeFolder("target")
    let file = try Self.writeFile("file", in: target)
    let folder = Self.makeFolder("links")
    for (name, destination) in ["log": file, "file-link": file, "folder-link": target] {
      try FileManager.default.createSymbolicLink(
        at: folder.appendingPathComponent(name), withDestinationURL: destination)
    }

    try await Self.openStore(in: folder)

    #expect(try Self.mode(of: folder) == 0o700)
    #expect(try Self.mode(of: target) == Self.openFolderMode)
    #expect(try Self.mode(of: file) == Self.openFileMode)
  }

  // MARK: - The folder of the user

  /// In a folder that the user names, only the modes of the output folder and of an old log
  /// change, and each output file is for the user only.
  @Test func onlyTheOutputChangesInAFolderOfTheUser() async throws {
    let folder = Self.makeFolder("user")
    try Self.writeFile("log", in: folder)
    try Self.writeFile("output/old.txt", in: folder)
    try #require(chmod(folder.appendingPathComponent("output").path, Self.openFolderMode) == 0)
    try Self.writeFile("notes.txt", in: folder)
    try Self.writeFile("sub/other.txt", in: folder)

    _ = try await Self.runCommand(storeDirectory: folder)

    #expect(try Self.mode(of: folder) == Self.openFolderMode)
    let modes = try Self.modes(in: folder)
    #expect(modes["log"] == 0o600)
    #expect(modes["output"] == 0o700)
    #expect(modes["notes.txt"] == Self.openFileMode)
    #expect(modes["sub"] == Self.openFolderMode)
    #expect(modes["sub/other.txt"] == Self.openFileMode)
    let newFiles = try Self.outputFiles(in: folder).filter { $0.lastPathComponent != "old.txt" }
    #expect(!newFiles.isEmpty)
    #expect(try newFiles.allSatisfy { try Self.mode(of: $0) == 0o600 })
  }

  // MARK: - The two owners of one folder

  /// When two sessions hold one folder, and one of them has it as the folder of the agent, only
  /// the user can read it. The sequence of the two leases makes no difference.
  @Test(arguments: [
    [ShellStorePermissions.FolderOwner.user, .agent], [.agent, .user],
  ])
  func aFolderOfTheAgentIsForTheUserOnlyInEachSequence(
    owners: [ShellStorePermissions.FolderOwner]
  ) async throws {
    let folder = Self.makeFolder("two-owners")
    try Self.writeFile("log", in: folder)
    try Self.writeFile("processes/note.txt", in: folder)

    var leases: [ShellStoreLease] = []
    for owner in owners {
      leases.append(try await ShellStores.shared.acquire(directory: folder, owner: owner))
    }

    #expect(leases[0].store === leases[1].store)
    #expect(try Self.mode(of: folder) == 0o700)
    #expect(
      try Self.modes(in: folder) == [
        "log": 0o600, ".gitignore": 0o600, "processes": 0o700, "processes/note.txt": 0o600,
      ])
    for lease in leases {
      await lease.release()
    }
  }

  /// The path tells whose folder it is, and not the setting: the default folder is the folder of
  /// the agent, also when `tools.shell.storeDirectory` names it, and also through a link.
  @Test func thePathTellsWhoseFolderItIs() throws {
    let agentFolder = Self.makeFolder("default")
    let parent = Self.makeFolder("parent")
    let link = parent.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: agentFolder)

    #expect(ShellStores.owner(of: agentFolder, agentFolder: agentFolder) == .agent)
    #expect(ShellStores.owner(of: link, agentFolder: agentFolder) == .agent)
    #expect(ShellStores.owner(of: parent, agentFolder: agentFolder) == .user)
  }

  /// A store that opens through a symbolic link to the default folder: the default folder and
  /// each item in it get the modes, and not only the log.
  @Test func theDefaultFolderGetsTheModesThroughALink() async throws {
    let agentFolder = Self.makeFolder("linked-default")
    try Self.writeFile("log", in: agentFolder)
    try Self.writeFile("processes/note.txt", in: agentFolder)
    let link = Self.makeFolder("link-parent").appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: agentFolder)

    try await Self.openStore(in: link, owner: ShellStores.owner(of: link, agentFolder: agentFolder))

    #expect(try Self.mode(of: agentFolder) == 0o700)
    #expect(
      try Self.modes(in: agentFolder) == [
        "log": 0o600, ".gitignore": 0o600, "processes": 0o700, "processes/note.txt": 0o600,
      ])
  }

  /// A store that opens through a symbolic link to a folder that is not the default folder: the
  /// folder is a folder of the user, so only the mode of the log changes.
  @Test func aLinkToAnOtherFolderGivesAFolderOfTheUser() async throws {
    let agentFolder = Self.makeFolder("unlinked-default")
    let userFolder = Self.makeFolder("linked-user")
    try Self.writeFile("log", in: userFolder)
    try Self.writeFile("notes.txt", in: userFolder)
    let link = Self.makeFolder("user-link-parent").appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: userFolder)

    try await Self.openStore(in: link, owner: ShellStores.owner(of: link, agentFolder: agentFolder))

    #expect(try Self.mode(of: userFolder) == Self.openFolderMode)
    let modes = try Self.modes(in: userFolder)
    #expect(modes["log"] == 0o600)
    #expect(modes["notes.txt"] == Self.openFileMode)
  }

  // MARK: - A change that fails

  /// A failed change of a mode gives one warning with no content of the file, and the store opens.
  @Test func aFailedChangeGivesAWarningAndTheStoreOpens() async throws {
    let folder = Self.makeFolder("locked")
    let locked = try Self.writeFile("log", in: folder)
    try Data(Self.secret.utf8).write(to: locked)
    try #require(chflags(locked.path, UInt32(UF_IMMUTABLE)) == 0)
    defer { chflags(locked.path, 0) }

    let records = try await TelemetryCapture.run(forbidding: [Self.secret]) { context in
      ShellStorePermissions(directory: folder, owner: .agent).prepare()
      return context.logRecords
    }

    #expect(
      records.map(\.metadata) == [
        ["path": "\(locked.path)", "errno": "1", "error": "Operation not permitted"]
      ])
    #expect(records.map(\.level) == [.warning])
    #expect(try Self.mode(of: folder) == 0o700)
    try await Self.openStore(in: folder)
  }

  /// A store directory that does not prepare gives the temporary store of Multitool. Only the user
  /// can read it.
  @Test func theTemporaryStoreIsForTheUserOnly() async throws {
    let file = try Self.writeFile("file", in: Self.makeFolder("no-folder"))

    let lease = try await ShellStores.shared.acquire(
      directory: file.appendingPathComponent("shell"), owner: .user)

    #expect(try Self.mode(of: lease.store.directory) == 0o700)
    #expect(try Self.modes(in: lease.store.directory).allSatisfy { $0.value == 0o700 || $0.value == 0o600 })
    #expect(try Self.mode(of: lease.store.directory.appendingPathComponent(".gitignore")) == 0o600)
    await lease.release()
  }

  /// A lease of the folder of the agent on a store that is open in the temporary folder of
  /// Multitool corrects the modes of the temporary folder, because the store writes there.
  @Test func aLeaseOfTheAgentCorrectsTheTemporaryStore() async throws {
    let directory = try Self.writeFile("file", in: Self.makeFolder("no-agent-folder"))
      .appendingPathComponent("shell")
    let first = try await ShellStores.shared.acquire(directory: directory, owner: .user)
    let later = try Self.writeFile("processes/note.txt", in: first.store.directory)
    try #require(chmod(first.store.directory.path, Self.openFolderMode) == 0)

    let second = try await ShellStores.shared.acquire(directory: directory, owner: .agent)

    #expect(try Self.mode(of: first.store.directory) == 0o700)
    #expect(try Self.mode(of: later) == 0o600)
    #expect(try Self.mode(of: later.deletingLastPathComponent()) == 0o700)
    await second.release()
    await first.release()
  }
}

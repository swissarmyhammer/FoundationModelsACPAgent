import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The record file of the addresses of the secrets (card ^m9df7c5): the
/// first record of a home, the policy of that first record, the notice of
/// it, and the doctor rows of the record.
@Suite struct SecretAddressBookTests {
  /// An entry of the user level.
  private static let userEntry = SecretAddressEntry(
    scope: .user, keyPath: "tools.mcp.github", kind: .mcpServer, name: "github",
    address: SecretAddress(
      text: "https://api.github.example.test/mcp",
      facts: ["url": "https://api.github.example.test/mcp"]))

  /// An entry of a project level.
  private static let projectEntry = SecretAddressEntry(
    scope: .project("/tmp/a-project"), keyPath: "tools.mcp.tracker", kind: .mcpServer,
    name: "tracker",
    address: SecretAddress(text: "/usr/local/bin/tracker-mcp", facts: ["command": "tracker"]))

  /// A cluster entry, as a record file of hotfix 3 holds it.
  private static let clusterEntry = SecretAddressEntry(
    scope: .user, keyPath: "cluster", kind: .cluster, name: "cluster",
    address: SecretAddress(text: "mac-studio.local", facts: ["hosts": "mac-studio.local"]))

  /// A record over a new file in a new folder.
  ///
  /// - Parameters:
  ///   - label: The label of the folder.
  ///   - firstUse: The policy of the first record.
  /// - Returns: The record.
  private static func book(
    label: String, firstUse: SecretAddressFirstUse = .current
  ) -> SecretAddressBook {
    SecretAddressBook(
      fileURL: makeResolvedDirectory(label: "SecretAddressBook-\(label)")
        .appendingPathComponent("addresses.json"),
      firstUse: firstUse)
  }

  // MARK: - The policy of the first record

  /// The policy of the agent now is trust on first use. To flip it to fail
  /// closed, change ``SecretAddressFirstUse/current`` and this expectation.
  @Test func theCurrentPolicyIsTrustOnFirstUse() {
    #expect(SecretAddressFirstUse.current == .trustOnFirstUse)
  }

  /// Trust on first use records the entries of the user level.
  @Test func trustOnFirstUseRecordsTheUserEntries() {
    #expect(
      SecretAddressFirstUse.trustOnFirstUse.firstRecords(of: [Self.userEntry, Self.projectEntry])
        == [Self.userEntry])
  }

  /// Fail closed records no entry.
  @Test func failClosedRecordsNoEntry() {
    #expect(SecretAddressFirstUse.failClosed.firstRecords(of: [Self.userEntry]).isEmpty)
  }

  // MARK: - The first record

  /// A home with no record file records the user entries at the first
  /// read.
  @Test func theFirstReadRecordsTheUserEntries() {
    let book = Self.book(label: "first")

    #expect(book.recordedEntries(firstUse: [Self.userEntry, Self.projectEntry]) == [Self.userEntry])
  }

  /// The first record happens one time: a later read with other entries
  /// records nothing more.
  @Test func theFirstRecordHappensOneTime() {
    let book = Self.book(label: "once")
    _ = book.recordedEntries(firstUse: [])

    #expect(book.recordedEntries(firstUse: [Self.userEntry]) == [])
  }

  /// A record with the fail closed policy holds no entry after the first
  /// read.
  @Test func aFailClosedFirstReadRecordsNoEntry() {
    let book = Self.book(label: "fail-closed", firstUse: .failClosed)

    #expect(book.recordedEntries(firstUse: [Self.userEntry]) == [])
  }

  /// A first record that cannot be saved gives no entry (fail closed): a
  /// later load must not trust the configuration of that time.
  @Test func aFirstRecordThatCannotBeSavedGivesNoEntries() throws {
    let folder = makeResolvedDirectory(label: "SecretAddressBook-read-only")
    let book = SecretAddressBook(fileURL: folder.appendingPathComponent("addresses.json"))
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }

    #expect(book.recordedEntries(firstUse: [Self.userEntry]) == nil)
  }

  /// A record path whose folder is a file is not a missing record: the read
  /// fails closed.
  @Test func aRecordPathThatCannotExistGivesNoEntries() throws {
    let folder = makeResolvedDirectory(label: "SecretAddressBook-not-a-folder")
    let file = folder.appendingPathComponent("secrets")
    try Data("x".utf8).write(to: file)
    let book = SecretAddressBook(fileURL: file.appendingPathComponent("addresses.json"))

    #expect(book.recordedEntries(firstUse: [Self.userEntry]) == nil)
  }

  /// A record file that a process removed after the first record makes no
  /// second first record: no entry resolves.
  @Test func aRemovedRecordMakesNoSecondFirstRecord() throws {
    let book = Self.book(label: "removed")
    _ = book.recordedEntries(firstUse: [Self.userEntry])
    try FileManager.default.removeItem(at: book.fileURL)

    #expect(book.recordedEntries(firstUse: [Self.userEntry]) == nil)
  }

  /// The doctor tells the person to enter the tokens again for a record that
  /// cannot be read, and never to remove the file.
  @Test func theDoctorFixOfAnUnreadableRecordIsNotARemoval() {
    #expect(!SecretAddressDoctor.unreadableFix.contains("remove"))
  }

  /// A record file with no mark of the first record gives no entry (fail
  /// closed).
  @Test func aRecordWithNoMarkGivesNoEntries() throws {
    let book = Self.book(label: "no-mark")
    _ = book.recordedEntries(firstUse: [Self.userEntry])
    try FileManager.default.removeItem(at: book.markerURL)

    #expect(book.recordedEntries(firstUse: [Self.userEntry]) == nil)
  }

  /// A person write over a record that cannot be used writes the mark too,
  /// so its record reads back.
  @Test func aPersonWriteOverAnUnusableRecordWritesTheMark() throws {
    let book = Self.book(label: "fallback-mark")
    try FileManager.default.createDirectory(
      at: book.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: book.fileURL)

    book.update(recording: [Self.userEntry], dropping: [], firstUse: [])

    #expect(book.recordedEntries(firstUse: []) == [Self.userEntry])
  }

  /// A record file that does not decode gives no entry: no reference
  /// resolves.
  @Test func anUnreadableRecordGivesNoEntries() throws {
    let book = Self.book(label: "unreadable")
    try FileManager.default.createDirectory(
      at: book.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: book.fileURL)

    #expect(book.recordedEntries(firstUse: [Self.userEntry]) == nil)
  }

  /// The record file is in the local root of the home, not in its synced
  /// root.
  @Test func theRecordFileIsInTheLocalRootOfTheHome() {
    let home = AgentHomeFixture.make(label: "SecretAddressBook-home")

    #expect(
      SecretAddressBook(home: home).fileURL.path.hasPrefix(home.local.path + "/"))
  }

  // MARK: - A person write

  /// A person write replaces the record of its entry.
  @Test func aPersonWriteReplacesTheRecordOfItsEntry() {
    let book = Self.book(label: "person")
    _ = book.recordedEntries(firstUse: [Self.userEntry])
    let moved = SecretAddressEntry(
      scope: .user, keyPath: Self.userEntry.keyPath, kind: .mcpServer, name: "github",
      address: SecretAddress(text: "https://new.example.test", facts: ["url": "new"]))

    book.update(recording: [moved], dropping: [], firstUse: [])

    #expect(book.recordedEntries() == [moved])
  }

  // MARK: - The notice

  /// The first record keeps its entries for one notice: the first take
  /// gives them.
  @Test func theFirstRecordKeepsItsEntriesForTheNotice() {
    let book = Self.book(label: "notice")
    _ = book.recordedEntries(firstUse: [Self.userEntry])

    #expect(book.takePendingNotice() == [Self.userEntry])
  }

  /// The notice goes out one time: a second take gives none.
  @Test func theNoticeGoesOutOneTime() {
    let book = Self.book(label: "notice-once")
    _ = book.recordedEntries(firstUse: [Self.userEntry])
    _ = book.takePendingNotice()

    #expect(book.takePendingNotice().isEmpty)
  }

  /// The notice lists each entry and its address, one line each.
  @Test func theNoticeListsEachEntryAndItsAddress() {
    let notice = SecretAddressNotice.notice(of: [Self.userEntry, Self.projectEntry])

    #expect(
      notice.description
        == "github \u{2192} https://api.github.example.test/mcp\n"
        + "tracker \u{2192} /usr/local/bin/tracker-mcp")
  }

  // MARK: - The doctor

  /// The doctor gives one row for each recorded entry, with its line.
  @Test func theDoctorListsEachRecordedEntry() async {
    let home = AgentHomeFixture.make(label: "SecretAddressBook-doctor")
    _ = SecretAddressBook(home: home).recordedEntries(firstUse: [Self.userEntry])

    let checks = await SecretAddressDoctor(home: home).runHealthChecks()

    #expect(
      checks.filter { $0.name == SecretAddressDoctor.entryCheckName }.map(\.message)
        == [Self.userEntry.line])
  }

  /// The doctor tells in one row that is not an error that the cluster is not bound.
  @Test func theDoctorSaysThatTheClusterIsNotBound() async {
    let home = AgentHomeFixture.make(label: "SecretAddressBook-doctor-cluster")

    let checks = await SecretAddressDoctor(home: home).runHealthChecks()

    #expect(
      checks.filter { $0.message == "The address of the cluster is not bound to its secret yet." }
        .map(\.status) == [.ok])
  }

  /// The doctor lists no cluster entry of a record file of hotfix 3.
  @Test func theDoctorListsNoClusterEntryOfAnOldRecord() async {
    let home = AgentHomeFixture.make(label: "SecretAddressBook-doctor-old")
    SecretAddressBook(home: home).update(
      recording: [Self.userEntry, Self.clusterEntry], dropping: [], firstUse: [])

    let checks = await SecretAddressDoctor(home: home).runHealthChecks()

    #expect(
      checks.filter { $0.name == SecretAddressDoctor.entryCheckName }.map(\.message)
        == [Self.userEntry.line])
  }

  // MARK: - A record file of hotfix 3

  /// A record file that holds a cluster entry reads with no fault, and the read ignores the
  /// cluster entry.
  @Test func anOldRecordWithAClusterEntryReadsWithoutIt() {
    let book = Self.book(label: "old-cluster")
    book.update(recording: [Self.userEntry, Self.clusterEntry], dropping: [], firstUse: [])

    #expect(book.recordedEntries() == [Self.userEntry])
  }

  /// The notice of a first record of hotfix 3 lists no cluster entry.
  @Test func theNoticeOfAnOldFirstRecordListsNoClusterEntry() {
    let book = Self.book(label: "old-notice")
    _ = book.recordedEntries(firstUse: [Self.userEntry, Self.clusterEntry])

    #expect(book.takePendingNotice() == [Self.userEntry])
  }

  /// The first read gives no cluster entry.
  @Test func theFirstReadGivesNoClusterEntry() {
    let book = Self.book(label: "first-cluster")

    #expect(book.recordedEntries(firstUse: [Self.userEntry, Self.clusterEntry]) == [Self.userEntry])
  }

  // MARK: - The address

  /// The text of the url of an http server holds the scheme, the host and
  /// the port only: no user, no path text, no query and no fragment.
  @Test func theShownURLHoldsNoSecretPart() {
    #expect(
      SecretAddress.shownURL("https://user:pw@host.example.test:8443/t0k3n/mcp?token=abc#frag")
        == "https://host.example.test:8443")
  }

  /// The text of an http server is the scheme, the host and the port of
  /// its url only.
  @Test func theTextOfAnHTTPServerIsItsSchemeHostAndPort() {
    let server = MCPServerConfiguration(
      name: "x",
      transport: .http(
        url: "https://user:pw@host.example.test:8443/t0k3n/mcp?token=abc&x=1#f",
        headers: ["Authorization": ConfiguredSecret(reference: "mcp.x.header.Authorization")]))

    #expect(server.secretAddress.text == "https://host.example.test:8443")
  }

  /// The text of a stdio server is the name of its program and the numbers
  /// of its arguments and of its environment names.
  @Test func theTextOfAStdioServerIsItsProgramAndCounts() {
    let server = MCPServerConfiguration(
      name: "x",
      transport: .stdio(
        command: "/opt/homebrew/bin/npx", args: ["-y", "@scope/pkg", "--token=abc"],
        env: ["T": ConfiguredSecret(reference: "free")]))

    #expect(server.secretAddress.text == "npx, 3 arguments, 1 environment name")
  }

  /// The text of the cluster is its host names.
  @Test func theTextOfTheClusterIsItsHostNames() throws {
    let cluster = try YAMLValue.dictionary([
      "enabled": .bool(true), "hosts": .array([.string("a.local"), .string("b.local")]),
      "user": .string("ml"), "password": .string("keychain:cluster-password"),
    ]).decoded(as: ClusterConfiguration.self)

    #expect(cluster.secretAddress?.text == "a.local, b.local")
  }

  /// Two addresses with the same facts are equal whatever their texts: a
  /// record keeps matching after a change of the display.
  @Test func theTextIsNotPartOfTheEquality() {
    #expect(
      SecretAddress(text: "old text", facts: ["url": "u"])
        == SecretAddress(text: "new text", facts: ["url": "u"]))
  }

  /// Two entries with the same scope, key path, kind and facts are equal
  /// whatever their names and texts.
  @Test func anEntryComparesOnItsKeyAndItsFacts() {
    let other = SecretAddressEntry(
      scope: .user, keyPath: Self.userEntry.keyPath, kind: .mcpServer, name: "renamed text",
      address: SecretAddress(text: "other", facts: ["url": "https://api.github.example.test/mcp"]))

    #expect(other == Self.userEntry)
  }

  /// Two stdio servers with other arguments have other addresses.
  @Test func otherArgumentsGiveAnotherAddress() {
    let first = MCPServerConfiguration(
      name: "x", transport: .stdio(command: "/bin/sh", args: ["-c", "a"], env: [:]))
    let second = MCPServerConfiguration(
      name: "x", transport: .stdio(command: "/bin/sh", args: ["-c", "b"], env: [:]))

    #expect(first.secretAddress != second.secretAddress)
  }
}

/// The search verbs of the files tool skip the folder of the record of the
/// addresses of the secrets when the session folder holds it (card
/// ^m9df7c5).
@Suite struct SecretAddressFilesExcludeTests {
  /// A session folder that holds the local root of the home gives one
  /// anchored pattern of the folder of the record.
  @Test func aSessionFolderThatHoldsTheHomeExcludesTheRecordFolder() {
    let root = makeResolvedDirectory(label: "SecretAddressFilesExclude-root")
    let home = AgentHome.makeCustom(
      synced: root.appendingPathComponent("synced", isDirectory: true),
      local: root.appendingPathComponent("local", isDirectory: true),
      projects: root.appendingPathComponent("projects", isDirectory: true))

    #expect(ToolCatalog.secretRecordExcludes(root: root, home: home) == ["/local/secrets/"])
  }

  /// A session folder that does not hold the local root gives no pattern.
  @Test func aSessionFolderOutsideTheHomeExcludesNothing() {
    let home = AgentHomeFixture.make(label: "SecretAddressFilesExclude-home")
    let root = makeResolvedDirectory(label: "SecretAddressFilesExclude-other")

    #expect(ToolCatalog.secretRecordExcludes(root: root, home: home).isEmpty)
  }
}


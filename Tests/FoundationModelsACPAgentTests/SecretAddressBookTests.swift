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

    book.recordPersonWrite([moved], removing: [], firstUse: [])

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

    #expect(checks.map(\.message) == [Self.userEntry.line])
  }

  // MARK: - The address

  /// The text of the address of an http server holds no user, no query and
  /// no fragment.
  @Test func theShownURLHoldsNoSecretPart() {
    #expect(
      SecretAddress.shownURL("https://user:pw@host.example.test:8443/mcp?token=abc#frag")
        == "https://host.example.test:8443/mcp")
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

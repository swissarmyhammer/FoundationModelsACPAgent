import Foundation
import FoundationModelsExtras
import Synchronization

/// The record of the addresses of the secrets (card ^m9df7c5): for each
/// entry of the configuration that holds a `keychain:` reference (an MCP
/// server, a web API key), the address that was in force when a person last
/// wrote that entry or its secret, and the free item name of each secret key
/// of the `cluster` section (``SecretAddressEntry/Kind/clusterItem``). The
/// hosts of the `cluster` section are not bound now
/// (``SecretAddressEntry/Kind/bound``): the record makes no entry of them,
/// and a read ignores such an entry that a record file of hotfix 3 holds.
///
/// A `keychain:` reference resolves only when its entry and the address of
/// the entry now are in the record (``ConfigurationLoader``). Else the
/// secret is not read: the MCP server does not connect, and the web API key
/// is not set. A person then enters the
/// secret again, which records the address of now. Thus a secret follows
/// its address, not only the name of its entry: a model that changes the
/// url of a server, or that gives the item of a cleared key to a new server,
/// cannot send the secret to a new host.
///
/// Only a write of a person makes or changes a record
/// (``SettingsPersonWrite``): a write through the GraphQL tunnel with a
/// viewer of a device of the user, such as the app, and only for the
/// entries whose address or secret that write sets, changes or confirms
/// (``SecretAddressWriteRecord``). A write with no viewer (a model, the
/// `settings` tool, a tool of a child run) never makes a record, and drops
/// the record of each entry that it adds, changes or removes. An
/// edit of `config.yaml` by hand never does: a person who edits the file by
/// hand enters the secret again in the app (Tools), or through the MCP
/// server registry of the app, which counts as a write of a person. There
/// is no path of the command line: such a path comes with the decision of
/// the user on a bind in the Keychain, because a shell can edit the record
/// file itself (limit 1). The first load of a home with
/// no record file records the entries of that time once
/// (``SecretAddressFirstUse``).
///
/// The record is a file of the state of this machine
/// (``AgentHome/secretAddressesFile``). It is not in `config.yaml` and not in
/// a project folder, and the files tool of a session does not reach it when
/// the session folder does not hold the local root of the home.
///
/// The limits of this record. Only a bind that the Keychain holds can close
/// them:
///
/// 1. A process of the user can edit the record file, for example a command
///    of the shell tool of a model. It can also remove the file and the mark
///    of the first record beside it, and the next load then records each
///    entry of that time as a first use. (With the mark and no file, no
///    entry resolves.)
/// 2. A stdio MCP server can keep its `command`, its `args` and its `env`
///    and change what it runs: a script file that the command runs, or
///    `npx <package>@latest`. The record cannot see that change.
/// 3. The record is for one Mac: `config.yaml` syncs, the record does not.
///    So a second Mac records the entries of its own first load as a first
///    use too.
/// 4. The working folder of a stdio server is not in its address.
/// 5. Each ACP connection over stdio or in memory counts as a device of the
///    user. So a shell of a model can start `acp-agent` and write as a
///    person, or start it with `--home` of its own folder, whose first load
///    trusts the configuration of that folder (the Keychain service does not
///    depend on the home). The shell is the boundary.
public struct SecretAddressBook: Sendable {
  /// The content of the record file.
  struct Content: Codable, Equatable, Sendable {
    /// Each recorded entry with its recorded address.
    var entries: [SecretAddressEntry] = []

    /// The entries of the first record that a person has not seen yet: the
    /// first new root session shows them in one notice
    /// (``SecretAddressNotice``), and the doctor lists each recorded entry.
    var pendingNotice: [SecretAddressEntry] = []

    /// The recorded entries of a bound kind (``SecretAddressEntry/Kind/bound``).
    /// A read gives only these: a cluster entry of a record file of hotfix 3
    /// is ignored, and it stays in the file.
    var boundEntries: [SecretAddressEntry] {
      entries.filter(\.kind.isBound)
    }
  }

  /// One lock for each record file of the process, so that two writes of
  /// one process never lose a record. Two processes can still write in
  /// turn; each write is atomic, and a lost record fails closed.
  private static let lock = Mutex(())

  /// The file of the record.
  public let fileURL: URL

  /// The policy of the first record of a home with no record file.
  let firstUse: SecretAddressFirstUse

  /// Makes a record over a file.
  ///
  /// - Parameters:
  ///   - fileURL: The JSON file of the record. The file does not have to
  ///     exist: the first load makes it.
  ///   - firstUse: The policy of the first record. The default is the
  ///     policy of the agent (``SecretAddressFirstUse/current``).
  init(fileURL: URL, firstUse: SecretAddressFirstUse = .current) {
    self.fileURL = fileURL
    self.firstUse = firstUse
  }

  /// Makes the record of a home.
  ///
  /// - Parameter home: The home of the host.
  public init(home: AgentHome) {
    self.init(fileURL: home.secretAddressesFile)
  }

  // MARK: - Reads

  /// The recorded entries for a load. A home with no record file first
  /// gets its first record (``SecretAddressFirstUse``) from `current`: the
  /// entries of the user level of the load.
  ///
  /// - Parameter current: The entries of the load now.
  /// - Returns: The recorded entries, or `nil` when the file cannot be read
  ///   or decoded: then no entry resolves (fail closed), and the log has an
  ///   error.
  func recordedEntries(firstUse current: [SecretAddressEntry]) -> Set<SecretAddressEntry>? {
    Self.lock.withLock { _ in
      readOrStart(firstUse: current).map { Set($0.boundEntries) }
    }
  }

  /// The recorded entries, for the doctor. A read makes no first record.
  ///
  /// - Returns: The entries in the order of the file, none when there is no
  ///   file, or `nil` when the file cannot be read or decoded.
  public func recordedEntries() -> [SecretAddressEntry]? {
    Self.lock.withLock { _ in
      switch (Self.state(of: fileURL), Self.state(of: markerURL)) {
      case (.present, .present):
        read()?.boundEntries
      case (.absent, .absent):
        []
      case (.present, .absent), (.present, .unknown), (.absent, .present), (.absent, .unknown),
        (.unknown, _):
        nil
      }
    }
  }

  // MARK: - Writes

  /// Records the address of each entry that a person wrote, and drops the
  /// record of each entry that a write drops (``SecretAddressWriteRecord``).
  /// A home with no record file first gets its first record from
  /// `current`. A record that cannot be used (it does not decode, it was
  /// removed after the first record, or it has no mark) is replaced by a
  /// new record of the written entries only, and the mark is written first.
  ///
  /// - Parameters:
  ///   - written: The entries that a person wrote, with their addresses now.
  ///   - removed: The entries whose record goes.
  ///   - current: The entries of the user level before the write, for a
  ///     first record.
  func update(
    recording written: [SecretAddressEntry], dropping removed: [SecretAddressEntry],
    firstUse current: [SecretAddressEntry]
  ) {
    guard !written.isEmpty || !removed.isEmpty else {
      return
    }
    Self.lock.withLock { _ in
      var content = readOrStart(firstUse: current) ?? Content()
      guard Self.state(of: markerURL) == .present || writeMarker() else {
        return
      }
      content.entries.removeAll { entry in
        (written + removed).contains { $0.isSameEntry(as: entry) }
      }
      content.entries += written.withUniqueKeyPaths
      write(content)
    }
  }

  /// Takes the entries of the first record that a person has not seen yet,
  /// one time: a second call gives none. An entry of a kind that is not
  /// bound (``SecretAddressEntry/Kind/bound``) is not given.
  ///
  /// - Returns: The entries, or none.
  func takePendingNotice() -> [SecretAddressEntry] {
    Self.lock.withLock { _ in
      guard Self.state(of: fileURL) == .present, Self.state(of: markerURL) == .present,
        var content = read(),
        !content.pendingNotice.isEmpty
      else {
        return []
      }
      let pending = content.pendingNotice
      content.pendingNotice = []
      write(content)
      return pending.filter(\.kind.isBound)
    }
  }

  // MARK: - The file

  /// Reads the file, or makes the first record when there is no file and
  /// there never was one.
  ///
  /// Only a record file that `lstat` gives as absent (`ENOENT`) is a
  /// missing record. Each other error, such as a folder that cannot be
  /// searched or a part of the path that is a file, fails closed. The first
  /// record writes a mark beside the file (``markerURL``) before the record:
  /// with the mark and no record file, a process removed the record, and no
  /// second first record happens; with a record file and no mark, the
  /// record did not come from a first record of this home, and it fails
  /// closed too. A first record that cannot be saved fails closed
  /// too, so a later load never trusts the configuration of that time.
  ///
  /// - Parameter current: The entries of the user level now.
  /// - Returns: The content, or `nil` when the file cannot be read or
  ///   decoded, was removed after the first record, or the first record
  ///   cannot be saved.
  private func readOrStart(firstUse current: [SecretAddressEntry]) -> Content? {
    switch (Self.state(of: fileURL), Self.state(of: markerURL)) {
    case (.present, .present):
      return read()
    case (.present, .absent), (.present, .unknown):
      ACPAgentTelemetry.logger(.configuration).error(
        "The record of the addresses of the secrets has no mark of its first record. No keychain reference resolves until a person enters each secret again.")
      return nil
    case (.absent, .absent):
      let first = firstUse.firstRecords(of: current)
      let content = Content(entries: first, pendingNotice: first)
      guard writeMarker(), write(content) else {
        return nil
      }
      Self.logFirstRecord(first)
      return content
    case (.absent, .present):
      ACPAgentTelemetry.logger(.configuration).error(
        "The record of the addresses of the secrets was removed after its first record. No keychain reference resolves until a person enters each secret again.")
      return nil
    case (.absent, .unknown), (.unknown, _):
      ACPAgentTelemetry.logger(.configuration).error(
        "The state of the record of the addresses of the secrets is not known. No keychain reference resolves.")
      return nil
    }
  }

  /// What `lstat` tells of a path.
  enum PathState: Equatable {
    /// The path is there: a file, a folder or a link.
    case present

    /// The path is not there (`ENOENT`).
    case absent

    /// `lstat` failed with another error.
    case unknown
  }

  /// What `lstat` tells of a path, with no link followed.
  ///
  /// - Parameter url: The file URL.
  /// - Returns: The state.
  static func state(of url: URL) -> PathState {
    var info = stat()
    guard lstat(url.path, &info) != 0 else {
      return .present
    }
    return errno == ENOENT ? .absent : .unknown
  }

  /// The name of the mark of the first record, beside the record file.
  static let markerName = "first-record-done"

  /// The mark of the first record of this home: it is there from the
  /// first record on, so a removed record file makes no second first
  /// record.
  var markerURL: URL {
    fileURL.deletingLastPathComponent().appendingPathComponent(Self.markerName)
  }

  /// Writes the mark of the first record.
  ///
  /// - Returns: `true` when the mark is written; `false` after an error in
  ///   the log.
  private func writeMarker() -> Bool {
    do {
      try FileManager.default.createDirectory(
        at: markerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data().write(to: markerURL, options: .atomic)
      return true
    } catch {
      ACPAgentTelemetry.logger(.configuration).error(
        "The mark of the first record of the addresses of the secrets cannot be written. No keychain reference resolves.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      return false
    }
  }

  /// Reads and decodes the file.
  ///
  /// - Returns: The content, or `nil` after an error in the log.
  private func read() -> Content? {
    do {
      return try JSONDecoder().decode(Content.self, from: Data(contentsOf: fileURL))
    } catch {
      ACPAgentTelemetry.logger(.configuration).error(
        "The record of the addresses of the secrets cannot be read. No keychain reference resolves.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      return nil
    }
  }

  /// The permissions of the record file: the user reads and writes it, and
  /// no other user can.
  private static let filePermissions = 0o600

  /// Writes the file with an atomic write. A write that fails gives an
  /// error in the log: the old record stays, and a changed entry then fails
  /// closed.
  ///
  /// - Parameter content: The content.
  /// - Returns: `true` when the file is written.
  @discardableResult
  private func write(_ content: Content) -> Bool {
    do {
      try FileManager.default.createDirectory(
        at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
      try encoder.encode(content).write(to: fileURL, options: .atomic)
      try FileManager.default.setAttributes(
        [.posixPermissions: Self.filePermissions], ofItemAtPath: fileURL.path)
      return true
    } catch {
      ACPAgentTelemetry.logger(.configuration).error(
        "The record of the addresses of the secrets cannot be written. A changed entry gets no secret.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      return false
    }
  }

  /// The metadata key of the entries of the first record in the log.
  private static let entriesMetadataKey = "entries"

  /// Writes the log record of a first record: each entry and the text of
  /// its address, one line each. The text holds no part that can hold a
  /// secret.
  ///
  /// - Parameter entries: The entries of the first record.
  private static func logFirstRecord(_ entries: [SecretAddressEntry]) {
    ACPAgentTelemetry.logger(.configuration).notice(
      "The agent recorded the address of each secret of the configuration for the first time.",
      metadata: [entriesMetadataKey: "\(entries.map(\.line).joined(separator: "\n"))"])
  }
}

/// The policy of the first record of the addresses of the secrets, for a
/// home with no record file (card ^m9df7c5). The user did not decide it yet;
/// the two options are:
///
/// - ``trustOnFirstUse``: the first load records the address of each entry
///   of the user level of that time, once for each home and never again,
///   and the log and a notice list them. An entry that a model changed
///   before that first load gets its secret.
/// - ``failClosed``: the first load records nothing. No secret resolves
///   until a person writes each entry again in the app.
///
/// A project entry never gets a first record: a first load in a cloned
/// repository must not trust the entries of that repository.
enum SecretAddressFirstUse: Sendable {
  /// The first load records each entry of the user level.
  case trustOnFirstUse

  /// The first load records nothing.
  case failClosed

  /// The policy of the agent now. Change this one value to change the
  /// policy.
  static let current = SecretAddressFirstUse.trustOnFirstUse

  /// The entries that a first record holds: the one function of the
  /// policy.
  ///
  /// - Parameter entries: The entries of the first load.
  /// - Returns: The entries of the user level for
  ///   ``trustOnFirstUse``, with no key path that occurs two times; none for
  ///   ``failClosed``.
  func firstRecords(of entries: [SecretAddressEntry]) -> [SecretAddressEntry] {
    switch self {
    case .trustOnFirstUse:
      entries.filter { $0.scope == .user }.withUniqueKeyPaths
    case .failClosed:
      []
    }
  }
}

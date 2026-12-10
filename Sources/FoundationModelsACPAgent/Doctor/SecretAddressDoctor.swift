import Foundation
import FoundationModelsExtras

/// The `doctor` component of the record of the addresses of the secrets
/// (``SecretAddressBook``, card ^m9df7c5): one row for each recorded entry,
/// with the address that its secret is tied to (`github → https://…`), so a
/// person sees the same list as the notice of the first record
/// (``SecretAddressNotice``).
///
/// A home with no record file and no first record gives one row that says
/// so: the next load makes the first record. A record file that cannot be
/// read, or that a process removed after the first record, gives one error
/// row: then no `keychain:` reference resolves.
///
/// While the cluster is not a bound kind (``SecretAddressEntry/Kind/bound``),
/// one more row tells it. That row is `ok`, not an error: the cluster works
/// as before the record. (The `HealthCheck` of FoundationModelsExtras has no
/// level for a note; `ok` is the level that is not a problem.)
///
/// The component reads the record only. It makes no first record, and it
/// reads no process environment, so a test drives it over a custom home in
/// a temporary folder.
public struct SecretAddressDoctor: Doctorable {
  /// The group every finding of this component belongs to.
  public static let category = "secrets"

  /// The check of one recorded entry.
  static let entryCheckName = "the address of a secret"

  /// The check of the record file itself.
  static let recordCheckName = "the record of the addresses of the secrets"

  /// The check of the cluster, which is not bound now.
  static let clusterCheckName = "the address of the cluster"

  /// What the check of the cluster says while the cluster is not bound.
  static let clusterNotBoundMessage = "The address of the cluster is not bound to its secret yet."

  /// What the record check says when no entry is recorded.
  static let emptyMessage =
    "no secret is tied to an address yet; the next load records the entries of the user level"

  /// The fix of a record file that cannot be read or was removed. Each
  /// token entered again in Tools of the app records its address again; the
  /// file is never removed, so no second first record trusts the
  /// configuration of now.
  static let unreadableFix = "enter each token again in Tools of the app"

  /// The record that the rows show.
  private let book: SecretAddressBook

  /// What this component is called in the doctor report.
  public let doctorName = SecretAddressDoctor.category

  /// The group its findings belong to.
  public let doctorCategory = SecretAddressDoctor.category

  /// Makes the component over the record of one home.
  ///
  /// - Parameter home: The resolved home of the agent.
  public init(home: AgentHome) {
    book = SecretAddressBook(home: home)
  }

  /// One row for each recorded entry, or one row for an empty or an
  /// unreadable record; then the row of the cluster while it is not bound.
  ///
  /// - Returns: The findings.
  public func runHealthChecks() async -> [HealthCheck] {
    recordChecks() + clusterChecks()
  }

  /// The row of the cluster: one `ok` row while the cluster is not a bound
  /// kind (``SecretAddressEntry/Kind/bound``), else none.
  ///
  /// - Returns: The findings.
  private func clusterChecks() -> [HealthCheck] {
    guard !SecretAddressEntry.Kind.cluster.isBound else {
      return []
    }
    return [
      .ok(name: Self.clusterCheckName, message: Self.clusterNotBoundMessage, category: Self.category)
    ]
  }

  /// One row for each recorded entry, or one row for an empty or an
  /// unreadable record.
  ///
  /// - Returns: The findings.
  private func recordChecks() -> [HealthCheck] {
    guard let entries = book.recordedEntries() else {
      return [
        .error(
          name: Self.recordCheckName,
          message:
            "the record file \(book.fileURL.path) cannot be read or was removed after its first "
            + "record; no keychain reference resolves",
          fix: Self.unreadableFix, category: Self.category)
      ]
    }
    guard !entries.isEmpty else {
      return [.ok(name: Self.recordCheckName, message: Self.emptyMessage, category: Self.category)]
    }
    return entries.map { entry in
      .ok(name: Self.entryCheckName, message: Self.message(of: entry), category: Self.category)
    }
  }

  /// The message of one recorded entry: its line, and the folder of a
  /// project entry.
  ///
  /// - Parameter entry: The entry.
  /// - Returns: The message.
  static func message(of entry: SecretAddressEntry) -> String {
    switch entry.scope {
    case .user:
      entry.line
    case .project(let path):
      "\(entry.line) (the project \(path))"
    }
  }
}

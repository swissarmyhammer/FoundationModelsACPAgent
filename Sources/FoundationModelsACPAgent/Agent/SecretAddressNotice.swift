import Foundation
import FoundationModelsACP

/// The notice of the first record of the addresses of the secrets (card
/// ^m9df7c5): the person sees one time which address each secret is tied to
/// now (``SecretAddressFirstUse``).
///
/// The first load of a home with no record file records each entry of the
/// user level, and keeps the list for the notice
/// (``SecretAddressBook/takePendingNotice()``). The first new root session
/// after that load sends the notice after the response of its
/// `session/new`, and keeps it in its history, as a notice of a model
/// change is kept (``ModelChangeNoticeRecord``), so a resume shows it again.
/// When no session opens, the person reads the same list in the doctor
/// (``SecretAddressDoctor``) and in the log record of the first record.
enum SecretAddressNotice {
  /// The title of the notice.
  static let title = "Tokens are now tied to these addresses:"

  /// The `kind` of the notice in its `_meta`.
  static let kind = "secretAddresses"

  /// The notice of a list of recorded entries: the title, and one line for
  /// each entry, `github → https://…`.
  ///
  /// - Parameter entries: The entries of the first record.
  /// - Returns: The notice.
  static func notice(of entries: [SecretAddressEntry]) -> Notice {
    Notice(
      severity: .info, title: title,
      description: entries.map(\.line).joined(separator: "\n"),
      meta: .object(["kind": .string(kind)]))
  }
}

extension RoutedACPAgent {
  /// Sends the notice of the first record of the addresses of the secrets
  /// (``SecretAddressNotice``) in a new root session, after the response of
  /// the current request, when the record has a list that no person saw.
  /// The history of the session keeps the notice. A session whose
  /// connection has no outbound path, or whose connection is not a device
  /// of the user (the trust `external`), takes no list, so the next session
  /// of a device of the user sends it.
  ///
  /// - Parameter sessionId: The new root session.
  func announceSecretAddresses(in sessionId: SessionId) {
    guard let starter = connections.starter(of: sessionId),
      connections.viewer(of: starter)?.trust == .userDevice,
      let connection = connections.path(forSession: sessionId)?.connection
    else {
      return
    }
    let pending = settingsStore.secretAddressBook.takePendingNotice()
    guard !pending.isEmpty else {
      return
    }
    let notice = SecretAddressNotice.notice(of: pending)
    if let record = ModelChangeNoticeRecord.record(of: notice) {
      sessions[sessionId]?.retainedHistory.apply(record)
      writeHistory(of: sessionId, indexesSearch: false)
    }
    connection.afterRespondingInCurrentInstrumentationContext { [weak connection] in
      await connection?.post(.notice(notice), in: sessionId)
    }
  }
}

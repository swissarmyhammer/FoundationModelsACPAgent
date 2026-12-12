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

/// The notice of a refused `cluster` section (card ^m9df7c5, review of the app
/// line): a new root session of a device of the user tells the person that the
/// cluster is off for this start, and why. The text holds no item name and no
/// secret value: the doctor names the item in its correction only
/// (``ConfigurationDoctor``).
enum ClusterRefusalNotice {
  /// The title of the notice.
  static let title = "The cluster is off."

  /// The `kind` of the notice in its `_meta`.
  static let kind = "clusterRefusal"

  /// The text of one warning of a refused cluster for a person, with no item
  /// name, or `nil` for a warning that does not refuse the cluster.
  ///
  /// - Parameter warning: A warning of ``ConfigurationLoader/loadUserCluster()``.
  /// - Returns: The text, or `nil`.
  static func personText(of warning: ConfigurationWarning) -> String? {
    switch warning {
    case .secretAddressChanged:
      warning.description
    case .otherItemSecret:
      SecretItemName.notOwnItemMessage
    case .sharedSecret:
      SecretItemName.sharedItemMessage
    case .unknownSection, .unknownToolSection, .cannotDisable, .unresolvedSecret,
      .unreadableSecret, .duplicateServerName, .projectServerChanged, .projectUserItem,
      .retiredKey, .replacedKey, .retiredSection, .unknownProfile, .noProfile, .noDefaultProfile,
      .unknownEffort:
      nil
    }
  }

  /// The notice of the warnings of a read of the cluster, or `nil` when no
  /// warning refuses the cluster.
  ///
  /// - Parameter warnings: The warnings of the read.
  /// - Returns: The notice, or `nil`.
  static func notice(of warnings: [ConfigurationWarning]) -> Notice? {
    let texts = warnings.compactMap(personText(of:))
    guard !texts.isEmpty else {
      return nil
    }
    return Notice(
      severity: .warning, title: title, description: texts.joined(separator: "\n"),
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
    guard isUserDeviceSession(sessionId) else {
      return
    }
    let pending = settingsStore.secretAddressBook.takePendingNotice()
    guard !pending.isEmpty else {
      return
    }
    keepAndPost(SecretAddressNotice.notice(of: pending), in: sessionId)
  }

  /// Sends the notice of a refused `cluster` section (``ClusterRefusalNotice``)
  /// in a new root session of a device of the user, after the response of the
  /// current request, when a read of the section now refuses it. The history
  /// of the session keeps the notice.
  ///
  /// - Parameters:
  ///   - sessionId: The new root session.
  ///   - workingDirectory: The working directory of the session.
  func announceClusterRefusal(in sessionId: SessionId, workingDirectory: URL) {
    guard isUserDeviceSession(sessionId) else {
      return
    }
    let loader = settingsStore.makeConfigurationLoader(workingDirectory: workingDirectory)
    // A section that does not decode stops no session: the doctor names it.
    let warnings = (try? loader.loadUserCluster().warnings) ?? []
    guard let notice = ClusterRefusalNotice.notice(of: warnings) else {
      return
    }
    keepAndPost(notice, in: sessionId)
  }

  /// Tells if the starter of a session is a device of the user, and the
  /// session has an outbound path.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: `true` for such a session.
  private func isUserDeviceSession(_ sessionId: SessionId) -> Bool {
    guard let starter = connections.starter(of: sessionId) else {
      return false
    }
    return connections.viewer(of: starter)?.trust == .userDevice
      && connections.path(forSession: sessionId) != nil
  }

  /// Keeps a notice in the history of a session, and sends it after the
  /// response of the current request.
  ///
  /// - Parameters:
  ///   - notice: The notice.
  ///   - sessionId: The session.
  private func keepAndPost(_ notice: Notice, in sessionId: SessionId) {
    guard let connection = connections.path(forSession: sessionId)?.connection else {
      return
    }
    if let record = ModelChangeNoticeRecord.record(of: notice) {
      sessions[sessionId]?.retainedHistory.apply(record)
      writeHistory(of: sessionId, indexesSearch: false)
    }
    connection.afterRespondingInCurrentInstrumentationContext { [weak connection] in
      await connection?.post(.notice(notice), in: sessionId)
    }
  }
}

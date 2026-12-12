import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import ULID

/// The receiver of the person notices of the sessions of an agent (card `^59ggexs`; D78 (c): a
/// model's change of an item shows to the person as a notice in the session).
///
/// A package posts one notice for each change that a model makes, through each door (`graphql`,
/// `tools.graphql` in a snippet, a child run), to `ToolContext.current?.personNoticeSink`. The
/// agent gives this sink to each session it makes or restores, and to the agent runs of the
/// session. The sink reads the root session of the call from the `ToolContext` of the call, and
/// the agent shows the notice in that session: it records the notice in the history of the session,
/// so a resume shows it again, and it posts it live when a connection holds the session. A scheduled
/// firing has no connection: its history keeps the notice.
struct SessionPersonNoticeSink: PersonNoticeSink {
  /// Shows one notice in a root session.
  private let show: @Sendable (PersonNotice, ULID) -> Void

  /// Makes the sink of the sessions of an agent.
  ///
  /// - Parameter agent: The agent. The sink does not keep it alive.
  init(agent: RoutedACPAgent) {
    show = { [weak agent] notice, root in
      Task { await agent?.showPersonNotice(notice, inSession: root) }
    }
  }

  /// Shows a notice in the root session of the current call. A notice with no current call has no
  /// session to show it in: the log records it, with no text of the notice.
  ///
  /// - Parameter notice: The notice.
  func post(_ notice: PersonNotice) {
    guard let root = ToolContext.current?.rootSessionID else {
      ACPAgentTelemetry.logger(.session).warning(
        "A person notice came with no current tool call, so no session shows it.",
        metadata: ["noun": .string(notice.noun), "change": .string(notice.kind.rawValue)])
      return
    }
    show(notice, root)
  }

  /// The session notice of a person notice: its text, and the noun, the item and the change in
  /// `_meta`.
  ///
  /// - Parameter notice: The person notice.
  /// - Returns: The notice of the session.
  static func sessionNotice(of notice: PersonNotice) -> Notice {
    let isFault = notice.isFault
    return Notice(
      severity: isFault ? .warning : .info, title: notice.text,
      meta: .object([
        "kind": .string(isFault ? faultKind : kind), "noun": .string(notice.noun),
        "itemID": .string(notice.itemID), "change": .string(notice.kind.rawValue),
      ]))
  }

  /// The `kind` of the notice in its `_meta`.
  static let kind = "personNotice"

  /// The `kind` in the `_meta` of a notice that is a fault for the person and no change of a
  /// model (``PersonNotice/Kind/notSaved``).
  static let faultKind = "personFault"
}

extension RoutedACPAgent {
  /// The receiver of the person notices of the sessions of this agent. Each session that the
  /// agent makes or restores gets it, and each agent run of a session.
  nonisolated var personNoticeSink: any PersonNoticeSink {
    SessionPersonNoticeSink(agent: self)
  }

  /// Shows a person notice in a root session (``SessionPersonNoticeSink``): records it in the
  /// history of the session, as a notice of a model change is kept (``ModelChangeNoticeRecord``),
  /// and posts it live when a connection holds the session. A notice of a fault
  /// (``PersonNotice/isFault``) goes out as a warning and is not kept as a model change.
  ///
  /// - Parameters:
  ///   - notice: The person notice.
  ///   - root: The Router id of the root session.
  func showPersonNotice(_ notice: PersonNotice, inSession root: ULID) async {
    let sessionId = SessionId(rawValue: root.description)
    let shown = SessionPersonNoticeSink.sessionNotice(of: notice)
    // A fault is no model change: the history keeps only the notices of model changes.
    if !notice.isFault, let record = ModelChangeNoticeRecord.record(of: shown),
      let entry = sessions[sessionId]
    {
      entry.retainedHistory.apply(record)
      writeHistory(of: sessionId, indexesSearch: false)
    }
    await connections.path(forSession: sessionId)?.connection.post(.notice(shown), in: sessionId)
  }
}

extension PersonNotice {
  /// `true` for a notice that tells a fault to the person, and no change that a model made
  /// (``PersonNotice/Kind/notSaved``).
  var isFault: Bool {
    kind == .notSaved
  }
}

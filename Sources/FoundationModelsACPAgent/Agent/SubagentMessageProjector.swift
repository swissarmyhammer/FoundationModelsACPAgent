import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter
import Synchronization

/// The `session_message` views of the messages between a caller and a child session.
///
/// A message has two views. The outgoing view is in the transcript of the sender. The incoming
/// view is in the transcript of the receiver. Each view has its own `messageId`. The two views
/// link only by ids: the incoming view names the outgoing view in `senderMessageId`, and the
/// outgoing view names the incoming view in `recipientMessageId`. Both ids derive from one key,
/// so the same message always gets the same two ids, also after a restore. A key sends its views
/// one time.
///
/// The object serves all sessions of one surface (``RunCallJoinTable/messages``). Each session
/// attaches an inbox (``attach(_:inbox:)``): the projector of the session gives the inbox. An
/// update that goes to an inbox goes through the projector of that session, so it keeps its order
/// with the events of the session, and a closed gate holds it until the announcement of the
/// session.
///
/// A message goes in two steps. The send step makes the outgoing view. The receive step makes the
/// incoming view, and never comes before the receiver got the message. A receive that comes
/// before the send waits for it. Each call that a session makes from its own events returns the
/// updates for the transcript of that session, so the session sends them at once, in the order of
/// its events. The call gives the updates for any other session to the inbox of that session.
///
/// Five routes make messages.
///
/// - The mail route (``sent(_:from:text:)``, ``delivered(_:to:)``). The `agents` tool attached a
///   record to the tool call that mailed the message. The send step is the record with its text.
///   The receive step is the `mailDelivered` event of the receiver.
/// - The message of a run (``bind(token:child:caller:)``, ``message(fromRun:key:text:receivedBy:)``).
///   A run of the call route posts a message to its caller. The caller journals it as a
///   `runMessage` event, which is both steps. A message whose run is not bound yet waits for the
///   bind. The session of the run ends after the caller handled that event, so the sender gets its
///   outgoing view and the link before its last state.
/// - The final message of a run (``finalReply(ofRun:text:)``, ``receivedFinal(ofRun:by:text:)``).
///   The send step is the end of the run, with its reply. The receive step is the `runSettled`
///   event of the caller. The caller can journal the end after the run retired its session, so
///   the outgoing view names the incoming view at once (the ids derive from the token). A run
///   with no reply (a failed or a cancelled run) has no outgoing view, and its incoming view
///   names none.
/// - The host mail route (``mailed(_:from:to:text:)``, ``delivered(_:to:)``). The host mailed the
///   result of a restored run to its caller through the session directory. The send step is the receipt of the directory. The receive step is the
///   `mailDelivered` event of the caller.
/// - The directory route (``directoryEventArrived(_:)``, ``learnDirectoryMessage(of:takenBy:)``,
///   ``delivered(_:to:)``, ``withdrawn(_:from:)``). The session directory delivered a message
///   from the user in another session, or from a session through the `sessions` tool (ACPA-6).
///   The send step is the `messageDelivered` event of the directory. The receive step is the
///   `mailDelivered` event of the target, or the `cancelled` event of the target when the target
///   marked the message read with `updateMessage` of the `sessions` group and its mail left the
///   queue. Only the target gets a view: the incoming view, with `SAH.SessionMessage` in
///   `_meta`. The host mail route also sends through the directory, so it records each of its
///   mails first (``expectHostMail(_:)``), and the directory route leaves that mail to it.
///
/// A class, because the sessions of a surface share one object. A `Mutex` guards the state. The
/// object calls an inbox after it left the lock, so an inbox can call the object.
final class SubagentMessageProjector: Sendable {
  /// Gives one update to the stream of a session. It never waits.
  typealias Inbox = @Sendable (SessionUpdate) -> Void

  /// The state, under its lock.
  private let state = Mutex(State())

  /// The session directory whose delivered messages the object shows, or `nil` for none.
  private let source: DirectoryMessageSource?

  /// Reads the events of ``source``.
  private let feed = DirectoryMessageFeed()

  /// Makes an object with no session.
  ///
  /// - Parameter directory: The session directory whose delivered messages the object shows, or
  ///   `nil` for none. The object reads its events until the object goes away.
  init(directory: (any SessionDirectory)? = nil) {
    source = directory.map(DirectoryMessageSource.init(directory:))
    if let directory {
      feed.start(reading: directory.events(), into: self)
    }
  }

  /// Stops the read of the events of the directory.
  deinit {
    feed.stop()
  }

  // MARK: - The sessions

  /// Attaches the inbox of a session. A second call for the same session replaces the inbox.
  ///
  /// - Parameters:
  ///   - session: The session.
  ///   - inbox: Gives one update to the stream of the session.
  func attach(_ session: SessionId, inbox: @escaping Inbox) {
    state.withLock { $0.inboxes[session] = inbox }
  }

  /// Detaches the inbox of a session at the end of the session. A view for the session then goes
  /// nowhere. Each entry of a message or a run of the session ends when no other session of the
  /// entry is attached. An entry whose other session is attached stays, because that session can
  /// still do the open step of the message.
  ///
  /// - Parameter session: The session that ended.
  func detach(_ session: SessionId) {
    state.withLock { $0.end(session) }
  }

  /// The number of entries that the object keeps for the messages and the runs, in all its
  /// tables.
  ///
  /// The tests use it to measure the life of the entries: an entry has no other effect that a
  /// client sees when it ends. No production code reads it.
  var entryCount: Int {
    state.withLock { $0.entryCount }
  }

  // MARK: - The mail route

  /// The send step of a message that the `agents` tool mailed. If the receiver took the mail
  /// already, the receive step follows at once.
  ///
  /// - Parameters:
  ///   - record: The record that the tool attached to the call.
  ///   - sender: The session that holds the call.
  ///   - text: The text of the message, from the arguments of the call.
  /// - Returns: The updates for the transcript of `sender`.
  func sent(_ record: SentMessageRecord, from sender: SessionId, text: String) -> [SessionUpdate] {
    let message = Message(
      key: record.mailId, sender: sender,
      recipient: SessionId(rawValue: record.receiverSessionId), text: text)
    return perform(as: sender) { $0.send(message) }
  }

  /// The receive step of a message that the `agents` tool, the host or the session directory
  /// mailed: a session took a mail. Any other mail, for example the mail of a prompt, sends
  /// nothing.
  ///
  /// - Parameters:
  ///   - mail: The mail that the session took.
  ///   - session: The session that took it.
  /// - Returns: The updates for the transcript of `session`.
  func delivered(_ mail: MailID, to session: SessionId) -> [SessionUpdate] {
    perform(as: session) {
      $0.receive(key: mail.value.description, by: session, text: nil)
    }
  }

  // MARK: - The directory route

  /// Reads one event of the session directory. Only `messageDelivered` changes the state: the
  /// directory delivered a message to an attached session, so the message waits for the take of
  /// its mail (``delivered(_:to:)``), or for the read in the inbox of the session
  /// (``withdrawn(_:from:)``). Each other event, for example a message that only went into a
  /// queue, changes nothing.
  ///
  /// - Parameter event: The event.
  func directoryEventArrived(_ event: SessionDirectoryEvent) async {
    guard case .messageDelivered(let message) = event, let source,
      isAttached(SessionId(rawValue: message.to.description))
    else {
      return
    }
    register(await source.describe(message))
  }

  /// Reads the directory for a mail that a session took, when the object does not know the mail
  /// yet. The two streams of events, of the directory and of the session, come in two tasks, so
  /// the take can come before the `messageDelivered` event. This read makes the view go out at
  /// the take, before the output of the turn. A mail that the directory did not deliver changes
  /// nothing.
  ///
  /// - Parameters:
  ///   - mail: The mail that the session took.
  ///   - session: The session that took it.
  func learnDirectoryMessage(of mail: MailID, takenBy session: SessionId) async {
    await learnDirectoryMessage(of: mail, for: session) { _ in true }
  }

  /// The receive step of a directory message that the session marked read with `updateMessage` of
  /// the `sessions` group: the mail of the message left the queue of the session before a take.
  /// The directory sends the `messageDelivered` event of the message at the read, and the target
  /// gets no take, so the cancel of the mail gives the incoming view. The two streams of events
  /// come in two tasks, so the cancel can come before the event. Then the object reads the
  /// directory, and accepts only a message that the target read. A mail that left the queue for
  /// another cause, for example a cancel of all the work of the session, has a message that is
  /// not read, and gives no view.
  ///
  /// - Parameters:
  ///   - mail: The mail that left the queue.
  ///   - session: The session whose queue held the mail.
  /// - Returns: The updates for the transcript of `session`. None for a mail that is not a
  ///   directory message that the session read, and none for a message that has its view.
  func withdrawn(_ mail: MailID, from session: SessionId) async -> [SessionUpdate] {
    await learnDirectoryMessage(of: mail, for: session) { $0.isRead }
    return perform(as: session) {
      $0.receiveWithdrawn(key: mail.value.description, by: session)
    }
  }

  /// Reads the directory for a mail of a session, when the object does not know the mail yet,
  /// and keeps the message when `isAccepted` accepts it.
  ///
  /// - Parameters:
  ///   - mail: The mail.
  ///   - session: The session that the mail went to.
  ///   - isAccepted: Tells if the object keeps the message that the directory gives.
  private func learnDirectoryMessage(
    of mail: MailID, for session: SessionId,
    accepting isAccepted: (FoundationModelsExtras.SessionMessage) -> Bool
  ) async {
    let key = mail.value.description
    guard let source, !state.withLock({ $0.knows(key) }),
      let message = await source.message(of: mail, takenBy: session), isAccepted(message)
    else {
      return
    }
    register(await source.describe(message))
  }

  /// Records a mail that the host mail route sends through the directory, before the send. The
  /// directory route then does not show it, and the views of the host mail route stay
  /// (``mailed(_:from:to:text:)``).
  ///
  /// - Parameter mail: The mail.
  func expectHostMail(_ mail: ExpectedHostMail) {
    state.withLock { $0.expectHostMail(mail) }
  }

  /// Forgets a host mail that the directory did not deliver.
  ///
  /// - Parameter mail: The mail that ``expectHostMail(_:)`` recorded.
  func forgetHostMail(_ mail: ExpectedHostMail) {
    state.withLock { _ = $0.takeHostMail(mail) }
  }

  /// Whether a session has an inbox here.
  ///
  /// - Parameter session: The session.
  /// - Returns: `true` when the session is attached.
  private func isAttached(_ session: SessionId) -> Bool {
    state.withLock { $0.inboxes[session] != nil }
  }

  /// Keeps a delivered message until the target takes its mail or reads it in its inbox. A take
  /// that came first gets the view now, in the inbox of the target.
  ///
  /// - Parameter message: The message.
  private func register(_ message: DirectoryMessage) {
    perform(as: nil) { $0.register(message) }
  }

  // MARK: - The host mail route

  /// The send step of a mail that the host sent for a run through the session directory: the
  /// result of a restored run, mailed to its caller session.
  /// The receive step is the `mailDelivered` event of the caller (``delivered(_:to:)``), and it
  /// can come first. All views go to the inboxes.
  ///
  /// - Parameters:
  ///   - mail: The id of the mail that the directory delivered.
  ///   - sender: The session of the run.
  ///   - recipient: The caller session that got the mail.
  ///   - text: The text of the mail.
  func mailed(_ mail: MailID, from sender: SessionId, to recipient: SessionId, text: String) {
    let message = Message(
      key: mail.value.description, sender: sender, recipient: recipient, text: text)
    perform(as: nil) { $0.send(message) }
  }

  // MARK: - The message of a run

  /// Binds a run to its two sessions, and sends the views of the messages that waited for it.
  /// All views go to the inboxes.
  ///
  /// - Parameters:
  ///   - token: The completion token of the `start agent` call that started the run.
  ///   - child: The session of the run.
  ///   - caller: The session that started the run.
  func bind(token: String, child: SessionId, caller: SessionId) {
    let run = Run(child: child, caller: caller)
    let token = token.uppercased()
    perform(as: nil) { state in
      state.runs[token] = run
      let waiting = state.waitingRunMessages.removeValue(forKey: token)?.messages ?? []
      return waiting.flatMap { state.runMessage($0, of: run) }
    }
  }

  /// Sends both steps of a message that a run posted to its caller. The caller session has the
  /// message when this call comes. A run that is not bound waits for the bind.
  ///
  /// - Parameters:
  ///   - token: The completion token of the `start agent` call that started the run.
  ///   - key: The key of the message. A message with a key that went out is not sent again.
  ///   - text: The text of the message.
  ///   - caller: The session that holds the message, which is the caller of the run.
  /// - Returns: The updates for the transcript of `caller`.
  func message(fromRun token: String, key: String, text: String, receivedBy caller: SessionId)
    -> [SessionUpdate]
  {
    let waiting = WaitingRunMessage(key: key, text: text)
    let token = token.uppercased()
    return perform(as: caller) { state in
      guard let run = state.runs[token] else {
        state.waitingRunMessages[token, default: WaitingRunMessages(caller: caller)]
          .messages.append(waiting)
        return []
      }
      return state.runMessage(waiting, of: run)
    }
  }

  // MARK: - The final message of a run

  /// The send step of the final message of a run: the end of the run. A run that is not bound
  /// sends nothing. The run ends when its final message is complete.
  ///
  /// - Parameters:
  ///   - token: The completion token of the `start agent` call that started the run.
  ///   - text: The reply of the run, or `nil` for a run that failed or was cancelled. A blank
  ///     reply is the same as none.
  func finalReply(ofRun token: String, text: String?) {
    let token = token.uppercased()
    perform(as: nil) { state in
      guard let run = state.runs[token] else {
        return []
      }
      let key = Self.finalKey(of: token)
      let deliveries: [Delivery]
      if let text, !text.allSatisfy(\.isWhitespace) {
        deliveries = state.send(
          Message(
            key: key, sender: run.child, recipient: run.caller, text: text,
            namesIncomingAtSend: true))
      } else {
        deliveries = state.sendNothing(
          Message(key: key, sender: run.child, recipient: run.caller, text: ""))
      }
      state.endRunIfSettled(token)
      return deliveries
    }
  }

  /// The receive step of the final message of a run: the caller journaled the end of the run.
  /// The caller journals the end after each message of the run, so the run ends when its final
  /// message is complete.
  ///
  /// - Parameters:
  ///   - token: The completion token of the `start agent` call that started the run.
  ///   - caller: The session that journaled the end of the run.
  ///   - text: The text that the caller got: the report of the end.
  /// - Returns: The updates for the transcript of `caller`.
  func receivedFinal(ofRun token: String, by caller: SessionId, text: String) -> [SessionUpdate] {
    let token = token.uppercased()
    return perform(as: caller) { state in
      let deliveries = state.receive(key: Self.finalKey(of: token), by: caller, text: text)
      state.endRunIfSettled(token)
      return deliveries
    }
  }

  /// The key of the final message of a run.
  ///
  /// - Parameter token: The completion token of the run, in upper case.
  /// - Returns: The key.
  private static func finalKey(of token: String) -> String {
    "final-\(token)"
  }

  // MARK: - The delivery

  /// Runs a step under the lock, then gives the updates of the step out in order. An update for
  /// the session `current` goes back to the caller. Each other update goes to the inbox of its
  /// session.
  ///
  /// - Parameters:
  ///   - current: The session that made the call, or `nil` for a call of no session.
  ///   - step: The step. It returns the updates to give.
  /// - Returns: The updates for `current`, in order.
  @discardableResult
  private func perform(as current: SessionId?, _ step: (inout State) -> [Delivery])
    -> [SessionUpdate]
  {
    let deliveries = state.withLock { step(&$0) }
    var inline: [SessionUpdate] = []
    for delivery in deliveries {
      if delivery.session == current {
        inline.append(delivery.update)
      } else {
        delivery.inbox?(delivery.update)
      }
    }
    return inline
  }
}

// MARK: - The types of the state

/// An entry of the state of a ``SubagentMessageProjector`` whose life follows the life of its
/// sessions. It ends when the last of its sessions ends.
private protocol SessionBound: Sendable {
  /// The sessions of the entry.
  var sessions: [SessionId] { get }
}

extension SubagentMessageProjector {
  /// One message between two sessions.
  fileprivate struct Message: SessionBound {
    /// The key of the message. The ids of both views derive from it.
    let key: String

    /// The session that sent the message.
    let sender: SessionId

    /// The session that got the message.
    let recipient: SessionId

    /// The text of the message, as the sender wrote it.
    let text: String

    /// Whether the outgoing view names the incoming view when it goes out. A message whose
    /// receive step can come after the sender session ended needs this.
    var namesIncomingAtSend = false

    /// The two sessions of the message.
    var sessions: [SessionId] { [sender, recipient] }

    /// The id of the outgoing view, in the transcript of the sender.
    var outgoingId: MessageId { MessageId(rawValue: "out-\(key)") }

    /// The id of the incoming view, in the transcript of the recipient.
    var incomingId: MessageId { .incomingView(of: key) }

    /// The outgoing view: the message with its text, for the transcript of the sender.
    var outgoingView: SessionUpdate {
      .sessionMessage(
        SessionMessage(
          messageId: outgoingId, content: .value([.text(TextContent(text: text))]),
          recipientMessageId: namesIncomingAtSend ? .value(incomingId) : .unchanged,
          recipientSessionId: .value(recipient), senderSessionId: .value(sender)))
    }

    /// The incoming view: the message with its text, for the transcript of the receiver.
    ///
    /// - Parameters:
    ///   - receiver: The session that got the message.
    ///   - text: The text that the receiver got.
    ///   - hasOutgoingView: Whether the incoming view names an outgoing view.
    /// - Returns: The update.
    func incomingView(receivedBy receiver: SessionId, text: String, hasOutgoingView: Bool = true)
      -> SessionUpdate
    {
      .sessionMessage(
        SessionMessage(
          messageId: incomingId, content: .value([.text(TextContent(text: text))]),
          recipientSessionId: .value(receiver),
          senderMessageId: hasOutgoingView ? .value(outgoingId) : .unchanged,
          senderSessionId: .value(sender)))
    }

    /// The patch that names the incoming view in the outgoing view. It changes nothing else.
    var linkView: SessionUpdate {
      .sessionMessage(
        SessionMessage(messageId: outgoingId, recipientMessageId: .value(incomingId)))
    }
  }

  /// A run that is bound to its two sessions.
  fileprivate struct Run: SessionBound {
    /// The session of the run.
    let child: SessionId

    /// The session that started the run.
    let caller: SessionId

    /// The two sessions of the run.
    var sessions: [SessionId] { [child, caller] }
  }

  /// The end of one session, and the sessions that are still attached.
  fileprivate struct SessionEnd {
    /// The session that ended.
    let session: SessionId

    /// The sessions that are still attached.
    let attached: Set<SessionId>

    /// Whether an entry ends with the session: the entry names the session, and no other session
    /// of the entry is attached.
    ///
    /// - Parameter entry: The entry.
    /// - Returns: `true` when the entry ends.
    func ends(_ entry: some SessionBound) -> Bool {
      entry.sessions.contains(session) && attached.isDisjoint(with: entry.sessions)
    }

    /// Removes each entry of a table that ends with the session.
    ///
    /// - Parameter table: The table.
    func sweep<Entry: SessionBound>(_ table: inout [String: Entry]) {
      table = table.filter { !ends($0.value) }
    }
  }

  /// A message of a run that waits for the bind of the run.
  fileprivate struct WaitingRunMessage: Sendable {
    /// The key of the message.
    let key: String

    /// The text of the message.
    let text: String
  }

  /// The messages of a run that wait for the bind of the run.
  fileprivate struct WaitingRunMessages: SessionBound {
    /// The session that got the messages, which is the caller of the run.
    let caller: SessionId

    /// The session of the entry: the caller.
    var sessions: [SessionId] { [caller] }

    /// The messages, in the order that they came.
    var messages: [WaitingRunMessage] = []
  }

  /// A key that is done. A second send of the key sends nothing.
  fileprivate struct DoneKey: SessionBound {
    /// The sessions of the message of the key.
    let sessions: [SessionId]
  }

  /// A receive step that came before its send step.
  fileprivate struct Receipt: SessionBound {
    /// The session that got the message.
    let session: SessionId

    /// The text that the session got, or `nil` for the text of the sender.
    let text: String?

    /// The session of the entry: the session that got the message.
    var sessions: [SessionId] { [session] }
  }

  /// An update, and the session whose transcript holds it.
  fileprivate struct Delivery: Sendable {
    /// The session whose transcript holds the update.
    let session: SessionId

    /// The inbox of the session, or `nil` when the session has none.
    let inbox: Inbox?

    /// The update.
    let update: SessionUpdate
  }

  /// The state that the lock guards.
  fileprivate struct State: Sendable {
    /// The inbox of each attached session.
    var inboxes: [SessionId: Inbox] = [:]

    /// The bound runs, by completion token in upper case.
    var runs: [String: Run] = [:]

    /// The messages of runs that are not bound yet, by completion token in upper case.
    var waitingRunMessages: [String: WaitingRunMessages] = [:]

    /// The messages whose send step is done and whose receive step is not, by key.
    var awaitingReceipt: [String: Message] = [:]

    /// The messages that have no outgoing view, and whose receive step is not done, by key.
    var withoutOutgoingView: [String: Message] = [:]

    /// The receive steps that came before their send step, by key.
    var earlyReceipts: [String: Receipt] = [:]

    /// The keys whose send step is done.
    var sentKeys: [String: DoneKey] = [:]

    /// The messages of the directory that wait for the take of their mail, or for the read in the
    /// inbox of the target, by key.
    var directoryMessages: [String: DirectoryMessage] = [:]

    /// The keys of the directory messages that are done: shown, or left to the host mail route.
    var directoryKeys: [String: DoneKey] = [:]

    /// The host mails that the route will send through the directory, the oldest first.
    var expectedHostMails: [ExpectedHostMail] = []

    /// The number of entries in all the tables.
    var entryCount: Int {
      runs.count + waitingRunMessages.count + awaitingReceipt.count + withoutOutgoingView.count
        + earlyReceipts.count + sentKeys.count + directoryMessages.count + directoryKeys.count
        + expectedHostMails.count
    }

    /// Whether the object knows the key of a message.
    ///
    /// - Parameter key: The key.
    /// - Returns: `true` when a route sent the key, or the directory gave it.
    func knows(_ key: String) -> Bool {
      sentKeys[key] != nil || directoryKeys[key] != nil || directoryMessages[key] != nil
    }

    /// Ends the entries of a session that ended: its inbox, and each entry of a message or a run
    /// of the session whose other sessions are not attached.
    ///
    /// - Parameter session: The session that ended.
    mutating func end(_ session: SessionId) {
      inboxes.removeValue(forKey: session)
      let end = SessionEnd(session: session, attached: Set(inboxes.keys))
      end.sweep(&runs)
      end.sweep(&waitingRunMessages)
      end.sweep(&awaitingReceipt)
      end.sweep(&withoutOutgoingView)
      end.sweep(&earlyReceipts)
      end.sweep(&sentKeys)
      end.sweep(&directoryMessages)
      end.sweep(&directoryKeys)
      expectedHostMails.removeAll(where: end.ends)
    }

    /// Ends a run whose final message is complete: the end of the run sent it, and the caller
    /// journaled it. The caller journals the end after each message of the run, so no message of
    /// the run needs the bind after that. A run whose final message is open stays.
    ///
    /// - Parameter token: The completion token of the run, in upper case.
    mutating func endRunIfSettled(_ token: String) {
      let key = SubagentMessageProjector.finalKey(of: token)
      guard sentKeys[key] != nil, awaitingReceipt[key] == nil, withoutOutgoingView[key] == nil
      else {
        return
      }
      runs.removeValue(forKey: token)
      waitingRunMessages.removeValue(forKey: token)
    }

    /// Records a host mail before its send.
    ///
    /// - Parameter mail: The mail.
    mutating func expectHostMail(_ mail: ExpectedHostMail) {
      expectedHostMails.append(mail)
    }

    /// Takes the record of a host mail.
    ///
    /// - Parameter mail: The mail.
    /// - Returns: `true` when a record matched.
    mutating func takeHostMail(_ mail: ExpectedHostMail) -> Bool {
      guard let index = expectedHostMails.firstIndex(of: mail) else {
        return false
      }
      expectedHostMails.remove(at: index)
      return true
    }

    /// Keeps a message of the directory until the take of its mail. A key that is done, a key
    /// that another route sent, and a host mail keep nothing. A take that came first gets the
    /// view now.
    ///
    /// - Parameter message: The message.
    /// - Returns: The deliveries. None, unless a take came first.
    mutating func register(_ message: DirectoryMessage) -> [Delivery] {
      guard directoryKeys[message.key] == nil, sentKeys[message.key] == nil else {
        return []
      }
      if let hostMail = message.hostMail, takeHostMail(hostMail) {
        markDone(message)
        return []
      }
      guard let receipt = earlyReceipts.removeValue(forKey: message.key) else {
        directoryMessages[message.key] = message
        return []
      }
      return deliverDirectoryView(of: message, to: receipt.session)
    }

    /// Marks a directory message done and gives its view to the session that took its mail.
    ///
    /// - Parameters:
    ///   - message: The message.
    ///   - session: The session that took the mail.
    /// - Returns: The delivery of the incoming view.
    mutating func deliverDirectoryView(of message: DirectoryMessage, to session: SessionId)
      -> [Delivery]
    {
      markDone(message)
      return [delivery(to: session, message.incomingView)]
    }

    /// The receive step of a directory message whose mail left the queue of the receiver,
    /// because the receiver read it in its inbox. Only a kept directory message gives a view.
    ///
    /// - Parameters:
    ///   - key: The key of the message.
    ///   - receiver: The session whose queue held the mail.
    /// - Returns: The delivery of the incoming view, or none when no directory message with the
    ///   key waits.
    mutating func receiveWithdrawn(key: String, by receiver: SessionId) -> [Delivery] {
      guard let message = directoryMessages.removeValue(forKey: key) else {
        return []
      }
      return deliverDirectoryView(of: message, to: receiver)
    }

    /// Records that a directory message is done: shown, or left to the host mail route.
    ///
    /// - Parameter message: The message.
    mutating func markDone(_ message: DirectoryMessage) {
      directoryKeys[message.key] = DoneKey(sessions: [message.recipient])
    }

    /// Records that the send step of a message is done.
    ///
    /// - Parameter message: The message.
    /// - Returns: `true` the first time. `false` when the key of the message was done already.
    mutating func markSent(_ message: Message) -> Bool {
      guard sentKeys[message.key] == nil else {
        return false
      }
      sentKeys[message.key] = DoneKey(sessions: message.sessions)
      return true
    }

    /// An update with the inbox of the session that gets it.
    ///
    /// - Parameters:
    ///   - session: The session whose transcript holds the update.
    ///   - update: The update.
    /// - Returns: The delivery.
    func delivery(to session: SessionId, _ update: SessionUpdate) -> Delivery {
      Delivery(session: session, inbox: inboxes[session], update: update)
    }

    /// The updates that finish a message when its receiver got it: the incoming view, then the
    /// patch that links the outgoing view to it. A message that named its incoming view at the
    /// send needs no patch.
    ///
    /// - Parameters:
    ///   - message: The message.
    ///   - receiver: The session that got the message.
    ///   - text: The text that the receiver got.
    /// - Returns: The deliveries, in order.
    func completion(of message: Message, receivedBy receiver: SessionId, text: String)
      -> [Delivery]
    {
      let incoming = delivery(
        to: receiver, message.incomingView(receivedBy: receiver, text: text))
      return message.namesIncomingAtSend
        ? [incoming] : [incoming, delivery(to: message.sender, message.linkView)]
    }

    /// The send step of a message. If the receive step came before, the message finishes.
    ///
    /// - Parameter message: The message.
    /// - Returns: The deliveries, in order. None for a key that was done.
    mutating func send(_ message: Message) -> [Delivery] {
      guard markSent(message) else {
        return []
      }
      let outgoing = delivery(to: message.sender, message.outgoingView)
      guard let receipt = earlyReceipts.removeValue(forKey: message.key) else {
        awaitingReceipt[message.key] = message
        return [outgoing]
      }
      return [outgoing]
        + completion(
          of: message, receivedBy: receipt.session, text: receipt.text ?? message.text)
    }

    /// The send step of a message that has no outgoing view. If the receive step came before, the
    /// incoming view goes out at once. It names no outgoing view.
    ///
    /// - Parameter message: The message. Its text is not used.
    /// - Returns: The deliveries. None for a key that was done.
    mutating func sendNothing(_ message: Message) -> [Delivery] {
      guard markSent(message) else {
        return []
      }
      guard let receipt = earlyReceipts.removeValue(forKey: message.key) else {
        withoutOutgoingView[message.key] = message
        return []
      }
      return incomingOnly(of: message, receivedBy: receipt.session, text: receipt.text ?? "")
    }

    /// The receive step of a message.
    ///
    /// - Parameters:
    ///   - key: The key of the message.
    ///   - receiver: The session that got the message.
    ///   - text: The text that the receiver got, or `nil` for the text of the sender.
    /// - Returns: The deliveries, in order. None when the send step did not come yet, and none
    ///   for a key that is not a message or was done.
    mutating func receive(key: String, by receiver: SessionId, text: String?) -> [Delivery] {
      if let message = awaitingReceipt.removeValue(forKey: key) {
        return completion(of: message, receivedBy: receiver, text: text ?? message.text)
      }
      if let message = withoutOutgoingView.removeValue(forKey: key) {
        return incomingOnly(of: message, receivedBy: receiver, text: text ?? "")
      }
      if let message = directoryMessages.removeValue(forKey: key) {
        return deliverDirectoryView(of: message, to: receiver)
      }
      if sentKeys[key] == nil {
        earlyReceipts[key] = Receipt(session: receiver, text: text)
      }
      return []
    }

    /// The incoming view of a message that has no outgoing view.
    ///
    /// - Parameters:
    ///   - message: The message.
    ///   - receiver: The session that got the message.
    ///   - text: The text that the receiver got.
    /// - Returns: The deliveries.
    func incomingOnly(of message: Message, receivedBy receiver: SessionId, text: String)
      -> [Delivery]
    {
      [
        delivery(
          to: receiver,
          message.incomingView(receivedBy: receiver, text: text, hasOutgoingView: false))
      ]
    }

    /// Both steps of a message of a run. A key that went out sends nothing.
    ///
    /// - Parameters:
    ///   - waiting: The key and the text of the message.
    ///   - run: The run that posted the message.
    /// - Returns: The deliveries, in order.
    mutating func runMessage(_ waiting: WaitingRunMessage, of run: Run) -> [Delivery] {
      let message = Message(
        key: waiting.key, sender: run.child, recipient: run.caller, text: waiting.text)
      let sent = send(message)
      guard !sent.isEmpty else {
        return []
      }
      return sent + receive(key: waiting.key, by: run.caller, text: nil)
    }
  }
}

/// A directory message waits for its target only.
extension DirectoryMessage: SessionBound {
  /// The session of the entry: the target of the message.
  fileprivate var sessions: [SessionId] { [recipient] }
}

/// A host mail waits for its two sessions.
extension ExpectedHostMail: SessionBound {
  /// The two sessions of the mail.
  fileprivate var sessions: [SessionId] { [sender, recipient] }
}

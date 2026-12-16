import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter
import Logging
import Synchronization

/// The one reader of the events of one ACP session, from the open of the
/// session to its close.
/// (See elicitation-plan tasks 1, 4 and 5, and `mailbox.md`, section 3, item 4.)
///
/// The projector reads `streamSessionEvents()` of each Router session that
/// the ACP session uses.
/// It is the root session. A model slot switch gives the projector a
/// restored session with the same id (``replace(with:)``).
/// It sends each event to the client through one
/// ``ACPEventTranslator``, in the order of one inbox.
/// Thus the client also gets an event that comes while no prompt is open.
/// Such an event is a run result or a compaction.
///
/// A prompt is one record in the projector.
/// The record holds its `MailID`, its prompt-state owner and the work to run at its end.
/// More than one prompt can be open.
/// The prompt opens before its mail goes into the session, so each event of the mail finds the record.
/// An event counts for a prompt (``PromptTally``) only when its origin holds the `MailID` of that prompt.
/// The prompt ends at the terminal event of its `MailID`: `answered`, `answerFailed`, `cancelled` or `lost`.
/// Later work goes to the client with no prompt open, and sends no state update.
/// An example is the answer that the mail of a background run starts.
///
/// One task reads the inbox and owns the translator, so no two events are
/// translated at the same time. The inbox has no bound: the Router
/// subscription and the inbox keep each event, and no event is lost.
actor SessionProjector {
  /// One prompt that the projector ends at the terminal event of its mail.
  struct Prompt: Sendable {
    /// The id of the mail of the prompt.
    let mailId: MailID

    /// The id of the Router session that the mail goes into. When that
    /// session closes with the prompt still open, the prompt ends.
    let sourceId: ULID

    /// The `awaitAnswer(of:)` of the Router session that the mail goes
    /// into.
    /// The typed error of a failed answer comes from it.
    let awaitAnswer: @Sendable (MailID) async throws -> SessionAnswer

    /// The prompt-state owner of the prompt.
    let owner: PromptStateOwner

    /// The model reference that the prompt generates with, for the logs.
    let modelName: String

    /// The model repo, the slot and the reasoning effort level of the
    /// prompt. The end of the prompt sends them with the generation facts
    /// of the turn (task ^kv57f15). Each fact is unknown by default.
    var turnModel = TurnModel()

    /// The work to run after the `idle` of the prompt went out, with the
    /// stop reason of that `idle`.
    /// It is the end of the telemetry and the clear of the prompt in the session table.
    let onEnd: @Sendable (StopReason) async -> Void
  }

  /// One source of outputs: a Router session that the projector reads.
  struct Source: Sendable {
    /// The id of the Router session.
    let id: ULID

    /// The Router session, which the answer of an elicitation goes back to.
    /// It is `nil` for a synthetic source of a test.
    let session: (any RoutedSession)?

    /// The identity of the Router session object, or `nil` for a synthetic source. A model slot
    /// switch gives the same id to a new session object, so only the identity tells the two
    /// sessions apart.
    var sessionIdentity: ObjectIdentifier? {
      session.map { ObjectIdentifier($0) }
    }
  }

  /// The reader of one source.
  private struct Reader {
    /// The task that moves the outputs of the source into the inbox.
    let task: Task<Void, Never>

    /// The Router session of the source, or `nil` for a synthetic source of a test.
    let session: (any RoutedSession)?
  }

  /// One item of the inbox, in the order that the projector handles it.
  enum Input: Sendable {
    /// The projector starts to read a source: the id of its Router session, and the identity of
    /// that session object, or `nil` for a synthetic source. It comes before each output of the
    /// source.
    case sourceAttached(ULID, session: ObjectIdentifier?)

    /// One output of a source that the projector reads.
    case output(SessionOutput, from: Source)

    /// The outputs of a source ended: its Router session closed.
    case sourceEnded(ULID)

    /// A prompt opens. It comes before the mail of the prompt.
    case openPrompt(Prompt)

    /// The mail of a prompt was refused, after the prompt opened.
    case mailRefused(MailID, message: String)

    /// The prompt of the mail was cancelled before its mail went into
    /// the session.
    case mailCancelled(MailID)

    /// `session/cancel` sent the `cancelAll()` signal with this id.
    case cancelSent(SignalID)

    /// A sender waits for the `signalDone` of this signal of a source
    /// (``SessionProjector/handleSentOutputs()``).
    case signalAwaited(SignalID, from: ULID, handled: CheckedContinuation<Void, Never>)

    /// The sender that waits for this signal does not wait behind a compaction any more: its task
    /// was cancelled.
    case signalWaitHurried(SignalID)

    /// One update of a slash command, which sends no Router event, and
    /// the wait of the sender for its send.
    case update(SessionUpdate, sent: CheckedContinuation<Void, Never>?)

    /// The run of the session ended, with this `idle`. It comes after the
    /// last output of each source, and the sender waits for its handling.
    case runEnded(IdleStateUpdate, handled: CheckedContinuation<Void, Never>)

    /// The hold on the final status of an `agents` call ends. The projector
    /// sends the statuses that the hold kept, in its own order.
    case releaseHold(token: String, handled: CheckedContinuation<Void, Never>)

    /// A caller starts a compaction of a source, and waits for its start
    /// (``SessionProjector/startCompaction(on:with:)``). It comes before each output of that
    /// compaction.
    /// The wait names the source, and the identity of the Router session object that compacts.
    case compactionWaitOpened(token: ULID, sourceId: ULID, session: ObjectIdentifier?)

    /// The caller of the wait `token` gives the id of its compaction, and waits until the
    /// projector handled the start or the end of that compaction.
    case compactionStartAwaited(token: ULID, id: String, handled: CheckedContinuation<Void, Never>)

    /// The task of the wait `token` was cancelled, so the wait ends.
    case compactionWaitCancelled(token: ULID)

    /// A caller waits until the projector handled each item that came before this one
    /// (``SessionProjector/drain(within:)``). It changes nothing.
    case barrier(handled: CheckedContinuation<Void, Never>)
  }

  /// The relay of the elicitations of the session, or `nil` when the agent
  /// has no bound connection.
  nonisolated let relay: ElicitationRelay?

  /// The join table of the session, which the translator writes.
  nonisolated let runCallJoins: RunCallJoinTable

  /// Tells the host that the projector handled the settlement of a run. The host waits on it
  /// after it completes a claimed call (``SettlementWatch``).
  nonisolated let settlements = SettlementWatch()

  /// The id of the ACP session.
  private nonisolated let sessionId: SessionId

  /// The pause of the tool calls at the orderly shutdown (task ^d6vzdkg). After
  /// ``InterruptedToolCalls/begin()``, the sends of this session carry no final status of a
  /// tool call, and the ``relay`` keeps a question whose client request fails. It is the value
  /// of the relay, when the projector has one.
  nonisolated let interruption: InterruptedToolCalls

  /// The input end of the inbox.
  private nonisolated let inbox: AsyncStream<Input>.Continuation

  /// The task that reads the inbox.
  private let consumer: Task<Void, Never>

  /// The reader of each Router session, keyed by the id of the session.
  private var readers: [ULID: Reader] = [:]

  /// Whether ``stop()`` ran.
  private var isStopped = false

  /// Makes the projector and starts its inbox reader. Call ``attach(_:from:)``
  /// for the root session before anything mails the session.
  ///
  /// - Parameters:
  ///   - sessionId: The id of the ACP session.
  ///   - parentSessionId: The id of the parent of the session, or `nil` for a root session.
  ///   - modelName: The model reference of the session, for the logs.
  ///   - send: The history sink of the session.
  ///   - shellSnapshot: The reader of the stored output of a settled run.
  ///   - relay: The elicitation relay, or `nil` for none.
  ///   - runCallJoins: The join table of the session.
  ///   - stateLedger: The state ledger of the session, which takes the
  ///     work events of each Router session, or `nil` for none.
  ///   - liftMailDeliveryPause: Lifts the pause of the mail delivery in force of the session. The
  ///     projector calls it at each `mailDelivered` event, after the translation of the event.
  ///     Router holds run mail only until the next user-type mail carries it, so a session that
  ///     takes a mail is not paused (``RoutedACPAgent/liftMailDeliveryPause(of:)``). Nothing by
  ///     default.
  ///   - mailTurnEnded: The end work of a turn that a mail started and that no prompt owns: a
  ///     delivered directory message, a user message from another session, or a mail of the
  ///     `agents` tool. The projector calls it at the terminal event of that mail, after each
  ///     update of the turn went into the history and before the `idle` of the turn. The agent
  ///     writes the retained history there (``RoutedACPAgent/writeHistory(of:)``). Nothing by
  ///     default.
  ///   - recordDelivery: Keeps one record of the mail delivery (``MailDeliveryRecord``) in the
  ///     retained history of the session, and sends it to no client. The projector calls it at
  ///     each `mailDelivered` event and at the end of each answer, after the translation of the
  ///     event (``MailDeliveryTrack``). Nothing by default.
  ///   - entryRecorded: The work after the record of each transcript entry, or `nil` for none.
  ///   - contextBreakdown: Measures the token count of each part of the context of the session
  ///     (Testudo D228). The projector calls it once for each `usage_update` of the end of a
  ///     prompt or of a run, and puts the breakdown in the `_meta` of that update
  ///     (``ContextBreakdown/meta(used:)``). A `nil` breakdown, as a count that failed, leaves
  ///     the update with no breakdown. The `usage_update` of a compaction has no breakdown.
  ///     Nothing by default.
  ///   - contextFit: Measures whether the window of the model holds the agent of the session
  ///     (``ContextFit``). The reporter of the compactions calls it for a compaction that left
  ///     the context as it was. `nil` by default, and then the error of such a compaction has no
  ///     numbers.
  init(
    sessionId: SessionId,
    parentSessionId: SessionId? = nil,
    modelName: String,
    send: @escaping SessionUpdateSink,
    shellSnapshot: @escaping ShellSnapshotProvider = { _ in nil },
    relay: ElicitationRelay?,
    runCallJoins: RunCallJoinTable,
    stateLedger: SessionStateLedger? = nil,
    liftMailDeliveryPause: @escaping @Sendable () async -> Void = {},
    mailTurnEnded: @escaping @Sendable () async -> Void = {},
    recordDelivery: @escaping @Sendable (SessionUpdate) async -> Void = { _ in },
    entryRecorded: (@Sendable () async -> Void)? = nil,
    contextBreakdown: @escaping @Sendable () async -> ContextBreakdown? = { nil },
    contextFit: @escaping @Sendable () async -> ContextFit? = { nil }
  ) {
    self.relay = relay
    let interruption = relay?.interruption ?? InterruptedToolCalls()
    self.interruption = interruption
    self.runCallJoins = runCallJoins
    self.sessionId = sessionId
    // The final status of an `agents` call waits for the end of its child
    // (``AgentCallHolds``). Each send of the session goes through the hold.
    // The ledger learns of each update after the update went out, below the hold. So a call
    // whose final status the hold keeps back stays on the background list.
    let background = BackgroundWatch()
    let announcing =
      stateLedger.map { background.reporting(sentThrough: send, to: $0.backgroundReport) } ?? send
    let send = interruption.filtering(runCallJoins.deferringFinalStatus(of: announcing))
    let (stream, inbox) = AsyncStream.makeStream(of: Input.self)
    let settlements = self.settlements
    self.inbox = inbox
    // The views of the messages between a caller and a child go through the inbox. So a view
    // keeps its order with the events of the session.
    runCallJoins.messages.attach(sessionId) { update in
      inbox.yield(.update(update, sent: nil))
    }
    runCallJoins.openProjection()
    consumer = Task {
      var state = ProjectionState(
        translator: ACPEventTranslator(
          sessionId: sessionId, parentSessionId: parentSessionId, send: send, modelName: modelName,
          shellSnapshot: shellSnapshot,
          runCallJoins: runCallJoins),
        send: send,
        holds: runCallJoins.holds,
        relay: relay,
        stateLedger: stateLedger,
        background: background,
        settlements: settlements,
        liftMailDeliveryPause: liftMailDeliveryPause,
        mailTurnEnded: mailTurnEnded,
        recordDelivery: recordDelivery,
        contextBreakdown: contextBreakdown)
      state.translator.entryRecorded = entryRecorded
      state.translator.contextFit = contextFit
      if let relay {
        let endElicitation: ElicitationEndHandler = { end in await relay.end(end) }
        state.translator.endElicitation = endElicitation
        let completeElicitation: ElicitationCompletionHandler = { completion in
          await relay.complete(completion)
        }
        state.translator.completeElicitation = completeElicitation
      }
      for await input in stream {
        await state.handle(input)
      }
      // No settlement comes after the last input, so no host waits for one.
      settlements.close()
      // No `signalDone` and no compaction event comes after the last input, so no sender waits
      // for one.
      state.endSignalWaits { _ in true }
      state.endCompactionWaits { _ in true }
      await state.closeDetachedCalls()
      await state.endOpenPrompts(stop: .cancelled)
      // Router ended each open question before the end of the feed.
      // A round trip that is still in flight is a defect.
      // The relay ends it with a warning, so its tool resumes.
      await relay?.drainOpenRoundTrips()
    }
  }

  /// Reads the events of the session that replaces the session of the same id.
  /// A model slot switch restores the Router session with the id that it had.
  /// The caller closed the old session, so the reader of the old session ends
  /// after its last event. This method waits for that end and then reads the
  /// new session. The end of the old reader goes into the inbox before any
  /// event of the new session, so it never ends a prompt of the new session.
  /// The old reader stays in the table until the new reader takes its place,
  /// so ``handleSentOutputs()`` always finds one of them.
  /// After ``stop()``, do nothing.
  ///
  /// - Parameter session: The restored Router session to read.
  func replace(with session: any RoutedSession) async {
    let outputs = await session.streamSessionEvents()
    await readers[session.id]?.task.value
    guard !isStopped else {
      return
    }
    readers.removeValue(forKey: session.id)
    attach(outputs, from: Source(id: session.id, session: session))
  }

  /// Starts to read `outputs` as the outputs of `source`. A second call for
  /// the same source, and a call after ``stop()``, do nothing.
  ///
  /// - Parameters:
  ///   - outputs: The outputs, in order.
  ///   - source: The source of the outputs.
  func attach(_ outputs: AsyncStream<SessionOutput>, from source: Source) {
    guard !isStopped, readers[source.id] == nil else {
      return
    }
    let inbox = self.inbox
    inbox.yield(.sourceAttached(source.id, session: source.sessionIdentity))
    let task = Task {
      for await output in outputs {
        inbox.yield(.output(output, from: source))
      }
      inbox.yield(.sourceEnded(source.id))
    }
    readers[source.id] = Reader(task: task, session: source.session)
  }

  /// Waits until the projector handled each output that its Router sessions sent before this call.
  ///
  /// The outputs of a Router session wait in the stream of its reader, and then in the inbox. The
  /// projector cannot see how many outputs wait in that stream. So the call puts a mark behind
  /// them: it sends a signal to the session, and waits until the projector handled the
  /// `signalDone` of that signal. The signal is the cancel of a mail id that names no mail. Router
  /// defines that such a signal changes nothing and sends only its `signalDone`.
  ///
  /// The wait is for the projector and the signals of the session only. It is not for an answer or
  /// a run of the session. It also ends when the outputs of the session end and when the projector
  /// stops, because a closed session sends no `signalDone`. A source with no Router session gets no
  /// wait.
  ///
  /// Router runs the signals of a session one at a time, and a compaction is a signal too. So the
  /// mark waits behind a compaction that runs, and only the close of the session cancels a
  /// compaction. A caller that must not wait for that cancels the task of this call. The wait then
  /// ends at once while the session compacts, after the items that are in the inbox. With no
  /// compaction, the mark is on its way, and the wait still ends with it. Router sends
  /// `compactionStarted` before the work of a compaction, so a compaction never hides.
  /// A message that the projector did not get before the end of a cancelled wait can have no view.
  ///
  /// The signal and its item in the inbox have no suspension between them, and each step reads the
  /// table of the readers again. So ``replace(with:)`` cannot put a new session of the same id
  /// between the two, and no wait is for a signal of a session that is gone.
  func handleSentOutputs() async {
    for sourceId in Array(readers.keys) {
      guard let session = readers[sourceId]?.session else {
        continue
      }
      let signal = session.cancel(MailID())
      await withTaskCancellationHandler {
        await Self.yieldAndWait(to: inbox) { .signalAwaited(signal, from: sourceId, handled: $0) }
      } onCancel: {
        inbox.yield(.signalWaitHurried(signal))
      }
    }
  }

  /// Starts a compaction of the Router session of `source` with `start`, and waits until the
  /// projector handled the start or the end of that compaction.
  ///
  /// Router sends the work event of a requested compaction before the start of the compaction:
  /// the compaction holds its lease from before `RoutedSession.compact(prompt:budget:)` returns. So
  /// when this wait ends, the state ledger took the work of the compaction, and the end of a prompt
  /// after this wait sends no `idle` while the compaction runs.
  ///
  /// The open of the wait goes into the inbox before `start` runs, thus before each output of the
  /// compaction. Until the caller gives the id of its compaction, the projector keeps the id of
  /// each compaction of the source that started or ended. So a start that came first still ends
  /// the wait.
  ///
  /// The wait also ends when the outputs of the source end, when the projector stops, and when
  /// the task of the call is cancelled. It ends at once when the projector does not read the
  /// session object of `source` when it takes the open: a model slot switch gave the id to a new
  /// session, and the old session, which is closed, skips the compaction and sends no event.
  /// The caller keeps `source` until the call returns, so its session object and the new one are
  /// both alive, and their identities differ.
  ///
  /// - Parameters:
  ///   - source: The Router session that compacts.
  ///   - start: Starts the compaction and gives the id of its signal.
  /// - Returns: The id that `start` gave.
  nonisolated(nonsending) func startCompaction(
    on source: Source, with start: () -> SignalID
  ) async -> SignalID {
    let token = ULID()
    inbox.yield(
      .compactionWaitOpened(token: token, sourceId: source.id, session: source.sessionIdentity))
    let signal = start()
    await withTaskCancellationHandler {
      await Self.yieldAndWait(to: inbox) {
        .compactionStartAwaited(token: token, id: signal.description, handled: $0)
      }
    } onCancel: { [inbox] in
      inbox.yield(.compactionWaitCancelled(token: token))
    }
    return signal
  }

  /// Opens a prompt.
  /// Call it before the mail of the prompt goes into the session.
  /// Then the projector has the record when the first event of the mail comes.
  ///
  /// - Parameter prompt: The prompt.
  nonisolated func open(_ prompt: Prompt) {
    inbox.yield(.openPrompt(prompt))
  }

  /// Tells the projector that the session refused the mail of an open prompt.
  /// The prompt ends with the error text as an agent message.
  /// It also ends with an `idle` with the `error` stop reason (task ^he1rmw6, decision G3).
  ///
  /// - Parameters:
  ///   - mailId: The id of the refused mail.
  ///   - error: The error that `mail(_:)` threw.
  nonisolated func refuseMail(_ mailId: MailID, error: any Error) {
    inbox.yield(.mailRefused(mailId, message: String(describing: error)))
  }

  /// Tells the projector that the prompt of the mail `mailId` was
  /// cancelled before its mail went into the session. The prompt ends as
  /// `cancelled`, and no mail goes in.
  ///
  /// - Parameter mailId: The id of the mail that the prompt did not send.
  nonisolated func cancelUnsentMail(_ mailId: MailID) {
    inbox.yield(.mailCancelled(mailId))
  }

  /// Tells the projector the id of the `cancelAll()` signal of a
  /// `session/cancel`.
  /// Each open prompt that the cancel reached ends as `cancelled`.
  /// It ends no later than the `signalDone` event of that signal.
  /// So the `idle` with the `cancelled` stop reason ends the cancel (an ACP
  /// rule; task ^9xs24pn, decision G6).
  ///
  /// - Parameter signal: The id of the `cancelAll()` signal.
  nonisolated func cancelSent(_ signal: SignalID) {
    inbox.yield(.cancelSent(signal))
  }

  /// The sink of a slash command.
  /// Each update goes through the inbox.
  /// So it keeps its order with the events of the session.
  /// The sink returns when the update went out.
  /// So the end of the command comes after each update of the command.
  /// The state ledger of the session sends the end of the command.
  /// After ``stop()``, an update goes nowhere.
  nonisolated var commandSink: SessionUpdateSink {
    { [inbox] update in
      await Self.yieldAndWait(to: inbox) { .update(update, sent: $0) }
    }
  }

  /// Offers one item to the inbox, and suspends until the consumer handled
  /// it.
  /// Five senders wait for their item: the command sink, the end of a run, the end of a hold, the
  /// wait for the sent outputs, and the wait for the start of a compaction.
  /// They use this one handshake.
  /// The call stays on the actor of the sender until the item is in the inbox.
  ///
  /// - Parameters:
  ///   - inbox: The input end of the inbox.
  ///   - ifTerminated: The work to do when the inbox is terminated and the
  ///     item went nowhere. It runs before the wait ends. Nothing by default.
  ///   - makeInput: Makes the item from the continuation that the consumer
  ///     resumes when it handled the item.
  private nonisolated(nonsending) static func yieldAndWait(
    to inbox: AsyncStream<Input>.Continuation,
    ifTerminated: () -> Void = {},
    _ makeInput: (CheckedContinuation<Void, Never>) -> Input
  ) async {
    await withCheckedContinuation { handled in
      if case .terminated = inbox.yield(makeInput(handled)) {
        ifTerminated()
        handled.resume()
      }
    }
  }

  /// Ends the session of a run.
  /// It waits until each source sent its last output.
  /// Then it reports the usage of the run, and the end of the run with `idle`.
  /// The usage is that of this session only, with no cost.
  /// The `idle` goes out after each update that the session sent.
  /// It carries the stop reason of the run.
  /// The caller finishes the outputs of each source first.
  /// A source that never ends holds this call.
  ///
  /// - Parameter idle: The `idle` that tells how the run ended.
  func end(with idle: IdleStateUpdate) async {
    for reader in Array(readers.values) {
      await reader.task.value
    }
    await Self.yieldAndWait(to: inbox) { .runEnded(idle, handled: $0) }
  }

  /// Waits until the projector handled each item that is in its inbox now, or until `limit` passes.
  ///
  /// The inbox keeps its order, so the wait ends after the items that came before it: a tool call
  /// update that is still in the inbox is in the history when this returns `true`. The wait
  /// ignores a cancel of its task: a cancelled shutdown still reads a history that holds what the
  /// session sent. A stopped projector has nothing left to handle, and the wait ends at once.
  ///
  /// - Parameters:
  ///   - limit: The longest wait. A stuck session cannot hold the quit.
  ///   - bound: Returns when `limit` passed. The default sleeps on the clock; a test gives a
  ///     bound that it ends itself.
  /// - Returns: `true` when the inbox was drained, `false` at the limit.
  func drain(within limit: Duration, bound: @escaping DrainBound = SessionProjector.clockBound)
    async -> Bool
  {
    let outcome = DrainRace()
    let inbox = inbox
    return await withCheckedContinuation { (result: CheckedContinuation<Bool, Never>) in
      outcome.install(result)
      // Unstructured tasks: they do not inherit the cancel of the caller.
      Task {
        await Self.yieldAndWait(to: inbox) { .barrier(handled: $0) }
        outcome.finish(true)
      }
      Task {
        await bound(limit)
        outcome.finish(false)
      }
    }
  }

  /// The bound of a drain: it returns when the limit passed.
  typealias DrainBound = @Sendable (Duration) async -> Void

  /// The bound of a drain on the clock.
  static let clockBound: DrainBound = { limit in try? await Task.sleep(for: limit) }

  /// Drains the inboxes of all `projectors` at the same time, under one limit.
  ///
  /// A person who quits with many busy sessions waits for the slowest one, at most `limit` in
  /// total, and never for the sum of the limits.
  ///
  /// - Parameters:
  ///   - projectors: The projectors to drain.
  ///   - limit: The longest wait, for all of them together.
  ///   - bound: Returns when `limit` passed (``drain(within:bound:)``).
  /// - Returns: For each projector, in order, `true` when its inbox was drained and `false` at the limit.
  static func drain(
    _ projectors: [SessionProjector], within limit: Duration,
    bound: @escaping DrainBound = SessionProjector.clockBound
  ) async -> [Bool] {
    await withTaskGroup(of: (Int, Bool).self) { group in
      for (index, projector) in projectors.enumerated() {
        group.addTask { (index, await projector.drain(within: limit, bound: bound)) }
      }
      var drained = [Bool](repeating: false, count: projectors.count)
      for await (index, outcome) in group {
        drained[index] = outcome
      }
      return drained
    }
  }

  /// Ends the hold on the final status of the `agents` call of a run.
  /// It also sends the statuses that the hold kept.
  /// They go through the inbox.
  /// So each update that came before stays before them.
  /// Each update that comes after goes after them.
  /// After ``stop()``, the hold ends and the kept statuses go nowhere.
  ///
  /// - Parameter token: The completion token of the call that started the run.
  nonisolated func releaseHold(of token: String) async {
    await Self.yieldAndWait(
      to: inbox, ifTerminated: { _ = runCallJoins.holds.release(token) },
      { .releaseHold(token: token, handled: $0) })
  }

  /// Stops the projector after each item in the inbox. A prompt that is
  /// still open ends as `cancelled`. Safe to call more than one time.
  ///
  /// The reader of each source in `closed` reads to the natural end of its
  /// outputs.
  /// The caller closed that Router session, and the close ends
  /// the subscription after its last event.
  /// Thus the projector sends each event of a closed session.
  /// The stop does not depend on how a cancelled stream treats the outputs that it still holds.
  /// The stop cancels the reader of each other source.
  ///
  /// - Parameter closed: The ids of the sources whose outputs ended or
  ///   end without a cancel.
  func stop(after closed: Set<ULID> = []) async {
    guard !isStopped else {
      await consumer.value
      return
    }
    isStopped = true
    for (sourceId, reader) in readers {
      if !closed.contains(sourceId) {
        reader.task.cancel()
      }
      await reader.task.value
    }
    inbox.finish()
    await consumer.value
    // The end of the session ends the entries of its messages. It comes after the last item of the
    // inbox, because the translator still reads these entries for the last events of the session.
    runCallJoins.messages.detach(sessionId)
    runCallJoins.closeProjection()
  }
}

// MARK: - The state of the inbox reader

/// The state that the inbox reader of a ``SessionProjector`` owns: the
/// translator and the open prompts.
struct ProjectionState {
  /// One open prompt and its counts.
  struct OpenPrompt {
    /// The record of the prompt.
    let prompt: SessionProjector.Prompt

    /// The counts of the prompt.
    var tally = PromptTally()

    /// The time at which the prompt opened. The wall time of the turn
    /// starts here (task ^kv57f15).
    let openedAt = ContinuousClock.now

    /// The tool calls that went to the client while the prompt was open.
    /// So the end of the prompt can close each one that did not finish.
    /// It takes the tool-call updates of the prompt.
    /// It also takes the updates of each other work.
    /// An example is the settlement of a run of the prompt, which has the origin of its run mail.
    /// It never takes an update of another prompt.
    let toolCalls = PromptToolCalls()
  }

  /// The translator of the events of the session.
  var translator: ACPEventTranslator

  /// The history sink of the session.
  let send: SessionUpdateSink

  /// The holds on the final status of the `agents` calls of the surface.
  let holds: AgentCallHolds

  /// The relay of the elicitations of the session, or `nil`.
  let relay: ElicitationRelay?

  /// The state ledger of the session, or `nil` for a synthetic test that
  /// reads no work state.
  let stateLedger: SessionStateLedger?

  /// The watch of the runs that go on after their SDK call returned.
  let background: BackgroundWatch

  /// Tells the host that a settlement was handled.
  let settlements: SettlementWatch

  /// Lifts the pause of the mail delivery in force of the session, at each `mailDelivered` event.
  let liftMailDeliveryPause: @Sendable () async -> Void

  /// The end work of a turn that a mail started and that no prompt owns.
  let mailTurnEnded: @Sendable () async -> Void

  /// Keeps one record of the mail delivery in the retained history of the session.
  let recordDelivery: @Sendable (SessionUpdate) async -> Void

  /// Measures the token count of each part of the context of the session, for the `usage_update`
  /// of the end of a prompt or of a run (``contextUsage(of:)``).
  let contextBreakdown: @Sendable () async -> ContextBreakdown?

  /// The track of the mail delivery of each source, by the id of the source.
  var deliveryTracks: [ULID: MailDeliveryTrack] = [:]

  /// The open prompts, in the order that they opened. A stream message
  /// goes alone in its submission, so an event holds the `MailID` of at
  /// most one prompt.
  var open: [OpenPrompt] = []

  /// The counts of the events that belong to no open prompt: the run of a
  /// sub-agent session. The end of the run reports them in its one
  /// `usage_update` (``SessionProjector/end(with:)``). The counts are those
  /// of this session only. A parent never adds the counts of its child, and
  /// a child never adds the counts of its parent.
  var runTally = PromptTally()

  /// The `cancelAll()` signals of `session/cancel` whose `signalDone` did
  /// not come yet.
  var pendingCancels: Set<SignalID> = []

  /// The ids of the last signals that ended: the signal of each `signalDone` event, and the signal
  /// of each wait that ended, also with its source.
  /// So a ``SessionProjector/Input/cancelSent(_:)`` that comes after the event of its signal still finds it.
  /// The same is true for a ``SessionProjector/Input/signalAwaited(_:from:handled:)``.
  /// A ``SessionProjector/Input/signalWaitHurried(_:)`` that comes after the end of its wait does
  /// nothing.
  /// The reader of the session and the sender of the signal are two tasks.
  var recentEndedSignals = RecentIDSet<SignalID>(limit: Self.recentEndedSignalsLimit)

  /// The ids of the sources whose outputs did not end.
  var liveSources: Set<ULID> = []

  /// The identity of the Router session object that the projector reads now for each source. A
  /// synthetic source has no entry, so a lookup of it gives `nil`, as its own identity is.
  var readSessions: [ULID: ObjectIdentifier] = [:]

  /// The senders that wait for the `signalDone` of a signal, and the source of the signal.
  var signalWaits: [SignalID: (sourceId: ULID, handled: CheckedContinuation<Void, Never>)] = [:]

  /// The signals whose wait ends when the source compacts
  /// (``SessionProjector/Input/signalWaitHurried(_:)``). An id can come before its wait.
  var hurriedSignals: Set<SignalID> = []

  /// The ids of the sources that compact now.
  var compactingSources: Set<ULID> = []

  /// One wait for the start of a compaction that a caller started
  /// (``SessionProjector/startCompaction(on:with:)``).
  struct CompactionWait {
    /// What the wait knows.
    enum Phase {
      /// The caller did not give the id of its compaction yet. The set holds the id of each
      /// compaction of the source whose start or end the projector handled since the open.
      case opened(handledIds: Set<String>)

      /// The caller waits for the start or the end of the compaction `id`.
      case awaiting(id: String, handled: CheckedContinuation<Void, Never>)
    }

    /// The id of the Router session that compacts.
    let sourceId: ULID

    /// What the wait knows now.
    var phase = Phase.opened(handledIds: [])

    /// Ends the wait of the caller, when the caller waits.
    func end() {
      if case .awaiting(_, let handled) = phase {
        handled.resume()
      }
    }
  }

  /// The waits for the start of a compaction, by the token of each wait.
  var compactionWaits: [ULID: CompactionWait] = [:]

  /// The number of ids that ``recentEndedSignals`` keeps.
  static let recentEndedSignalsLimit = 64

  /// Handles one item of the inbox.
  ///
  /// - Parameter input: The item.
  mutating func handle(_ input: SessionProjector.Input) async {
    switch input {
    case .sourceAttached(let sourceId, let session):
      liveSources.insert(sourceId)
      readSessions[sourceId] = session
    case .output(let output, let source):
      await project(output, from: source)
    case .sourceEnded(let sourceId):
      liveSources.remove(sourceId)
      readSessions[sourceId] = nil
      compactingSources.remove(sourceId)
      endSignalWaits { $0 == sourceId }
      endCompactionWaits { $0 == sourceId }
      // A closed Router session sends no terminal for the mail of a
      // prompt that is still open on it. The end of the reader of a
      // replaced session does not stop the projector.
      for prompt in open.map(\.prompt) where prompt.sourceId == sourceId {
        await endPrompt(prompt.mailId, stop: .cancelled)
      }
      // Router sends no work event after `close()` starts, so the end
      // of the feed ends the work of that session.
      await stateLedger?.workEnded(on: sourceId)
    case .openPrompt(let prompt):
      open.append(OpenPrompt(prompt: prompt))
      translator.modelName = prompt.modelName
    case .mailRefused(let mailId, let message):
      guard let index = open.firstIndex(where: { $0.prompt.mailId == mailId }) else {
        return
      }
      let messageId = ACPEventTranslator.makeMessageId()
      open[index].tally.lastAgentMessageId = messageId
      await send(
        .agentMessageChunk(
          ContentChunk(content: .text(TextContent(text: message)), messageId: messageId)))
      await endPrompt(mailId, stop: .failed(message: message))
    case .mailCancelled(let mailId):
      await endPrompt(mailId, stop: .cancelled)
    case .cancelSent(let signal):
      if recentEndedSignals.contains(signal) {
        await endCancelledPrompts()
      } else {
        pendingCancels.insert(signal)
      }
    case .signalAwaited(let signal, let sourceId, let handled):
      signalWaits[signal] = (sourceId, handled)
      if recentEndedSignals.contains(signal) || !liveSources.contains(sourceId) {
        endSignalWait(signal)
      } else {
        endHurriedWaits()
      }
    case .signalWaitHurried(let signal):
      if !recentEndedSignals.contains(signal) {
        hurriedSignals.insert(signal)
        endHurriedWaits()
      }
    case .update(let update, let sent):
      await send(update)
      sent?.resume()
    case .barrier(let handled):
      handled.resume()
    case .runEnded(let idle, let handled):
      await endRun(with: idle)
      handled.resume()
    case .releaseHold(let token, let handled):
      for update in holds.release(token) {
        await send(.toolCallUpdate(update))
      }
      handled.resume()
    case .compactionWaitOpened(let token, let sourceId, let session):
      // A source that ended, or a session object that the projector does not read now (a model
      // slot switch replaced it), sends no compaction event. So the projector does not keep such
      // a wait, and the caller does not wait.
      if liveSources.contains(sourceId), readSessions[sourceId] == session {
        compactionWaits[token] = CompactionWait(sourceId: sourceId)
      }
    case .compactionStartAwaited(let token, let id, let handled):
      awaitCompaction(id, of: token, handled: handled)
    case .compactionWaitCancelled(let token):
      compactionWaits.removeValue(forKey: token)?.end()
    }
  }

  /// Takes the id of the compaction of the wait `token`. The wait ends at once when the projector
  /// already handled the start or the end of that compaction, or when the wait is gone: its source
  /// ended, the projector never kept it, or its task was cancelled.
  ///
  /// - Parameters:
  ///   - id: The id of the compaction.
  ///   - token: The token of the wait.
  ///   - handled: The caller, which waits until the wait ends.
  private mutating func awaitCompaction(
    _ id: String, of token: ULID, handled: CheckedContinuation<Void, Never>
  ) {
    guard case .opened(let handledIds) = compactionWaits[token]?.phase, !handledIds.contains(id)
    else {
      compactionWaits[token] = nil
      handled.resume()
      return
    }
    compactionWaits[token]?.phase = .awaiting(id: id, handled: handled)
  }

  /// Notes that the projector handled the start or the end of the compaction `id` of the source
  /// `sourceId`. The wait for that compaction ends. Each wait of the source whose caller did not
  /// give its id yet keeps the id.
  ///
  /// - Parameters:
  ///   - id: The id of the compaction.
  ///   - sourceId: The id of the source.
  private mutating func compactionHandled(_ id: String, from sourceId: ULID) {
    for (token, wait) in compactionWaits where wait.sourceId == sourceId {
      switch wait.phase {
      case .opened(var handledIds):
        handledIds.insert(id)
        compactionWaits[token]?.phase = .opened(handledIds: handledIds)
      case .awaiting(let awaited, _) where awaited == id:
        compactionWaits[token] = nil
        wait.end()
      case .awaiting:
        break
      }
    }
  }

  /// Ends each wait for the start of a compaction whose source sends no more output.
  ///
  /// - Parameter isEnded: Whether the source with this id sends no more output.
  mutating func endCompactionWaits(where isEnded: (ULID) -> Bool) {
    for (token, wait) in compactionWaits where isEnded(wait.sourceId) {
      compactionWaits[token] = nil
      wait.end()
    }
  }

  /// Translates one output.
  /// It counts the output for the open prompt whose mail its origin holds.
  /// It ends a prompt at the terminal event of its mail or at the stall bound.
  ///
  /// - Parameters:
  ///   - output: The output.
  ///   - source: The source that sent the output.
  private mutating func project(_ output: SessionOutput, from source: SessionProjector.Source) async
  {
    let event = output.event
    let index = open.firstIndex { output.origin.contains($0.prompt.mailId) }
    if let index, case .submissionStarted = event {
      await open[index].prompt.owner.promptDidStart()
    }
    translator.origin = output.origin
    translator.tally = index.map { open[$0].tally } ?? runTally
    let recorders = index.map { [open[$0].toolCalls] } ?? open.map(\.toolCalls)
    translator.send = recorders.reduce(send) { sink, toolCalls in toolCalls.recording(into: sink) }
    translator.relayElicitation = relayHandler(for: source.session)
    // The record of a delivered mail comes before the translation, so it comes before the view of
    // the mail. The record of the end of an answer comes after the translation, so it comes after
    // the reply of the answer.
    let delivery = deliveryTracks[source.id, default: MailDeliveryTrack()].record(of: event)
    if let delivery, case .delivered = delivery {
      await recordDelivery(delivery.update)
    }
    background.willTranslate(event)
    await translator.project(event)
    if let delivery, case .answerEnded = delivery {
      await recordDelivery(delivery.update)
    }
    for change in background.didTranslate(event, joins: translator.runCallJoins) {
      await stateLedger?.background(change)
    }
    // The update of the settlement went out, and the ledger took its change. A host that waits
    // for the settlement of a run goes on now.
    if case .runSettled(let operation) = event, operation.kind == .completed {
      settlements.settled(operation.correlationID)
    }
    // The work state of the session (elicitation-plan task 2): the ledger
    // sends `running` and `idle` from it. A prompt that ended at an
    // earlier event already gave the ledger its stop reason. A delivered mail lifts the pause of
    // the mail delivery.
    switch event {
    case .workStarted:
      await stateLedger?.workStarted(on: source.id)
    case .workEnded:
      await stateLedger?.workEnded(on: source.id)
    case .mailDelivered:
      // The session took a mail, so Router does not hold its run mail now.
      await liftMailDeliveryPause()
    case .compactionStarted(let start):
      compactingSources.insert(source.id)
      endHurriedWaits()
      compactionHandled(start.id, from: source.id)
    case .compaction(let result):
      compactingSources.remove(source.id)
      compactionHandled(result.id, from: source.id)
    case .compactionFailed(let failure):
      compactingSources.remove(source.id)
      compactionHandled(failure.id, from: source.id)
    default:
      break
    }
    if let index {
      open[index].tally = translator.tally
      let current = open[index]
      if case .generationStalled(let stall) = event,
        PromptExecution.endsPrompt(stall, sawOutput: current.tally.sawOutput)
      {
        PromptExecution.report(
          stall, sessionId: translator.sessionId, parent: translator.parentSessionId,
          modelName: current.prompt.modelName)
        await endPrompt(current.prompt.mailId, stop: .stalled(stall))
        return
      }
    } else {
      runTally = translator.tally
    }
    let endsMailTurn = endsTurnOfUnownedMail(event)
    for prompt in open.map(\.prompt) {
      if let stop = await Self.stop(
        of: event, ending: prompt, sessionId: translator.sessionId,
        parent: translator.parentSessionId)
      {
        await endPrompt(prompt.mailId, stop: stop)
      }
    }
    // The end of a prompt writes the history in the end work of the prompt. A turn that a mail
    // started has no prompt, so the projector starts the same end work here.
    if endsMailTurn {
      await mailTurnEnded()
    }
    if case .signalDone(let signal) = event {
      await signalDone(signal)
    }
  }

  /// Whether `event` is the terminal event of a turn that a mail started and that no open prompt
  /// owns. The terminal events are `answered`, `answerFailed`, `cancelled` and `lost`, as for a
  /// prompt (``stop(of:ending:sessionId:parent:)``). A terminal whose mails
  /// include the mail of an open prompt ends that prompt, and the end work of the prompt runs.
  ///
  /// - Parameter event: The event.
  /// - Returns: `true` when the event ends a turn that no open prompt owns.
  private func endsTurnOfUnownedMail(_ event: SessionEvent) -> Bool {
    let mailIds: [MailID]
    switch event {
    case .answered(let answer):
      mailIds = answer.mailIds
    case .answerFailed(let failure):
      mailIds = failure.mailIds
    case .cancelled(let id), .lost(let id):
      mailIds = [id]
    default:
      return false
    }
    return !open.contains { mailIds.contains($0.prompt.mailId) }
  }

  /// Ends the run of the session: the one `usage_update` of the run, then the end of the work
  /// state. The `usage_update` has the context of the last submission of the run and no cost.
  /// The cost of a child is unknown, not zero, and a client must not add the cost of a parent
  /// and of its children. The counts start again for a next run.
  ///
  /// - Parameter idle: The `idle` that tells how the run ended.
  private mutating func endRun(with idle: IdleStateUpdate) async {
    if let usage = await contextUsage(of: runTally) {
      await send(.usageUpdate(usage))
    }
    runTally = PromptTally()
    await stateLedger?.promptEnded(idle, started: false)
  }

  /// The one `usage_update` of a prompt or of a run, with the token count of each part of the
  /// context in its `_meta` (Testudo D228), or `nil` when no meter goes on the wire.
  ///
  /// The measure runs only when a meter goes on the wire, once for each end of a prompt or of a
  /// run. A measure that gives no breakdown leaves the update with no `_meta`, so the client
  /// clears the breakdown that it shows.
  ///
  /// - Parameter tally: The counts of the prompt or of the run.
  /// - Returns: The update, or `nil`.
  private func contextUsage(of tally: PromptTally) async -> UsageUpdate? {
    guard var usage = tally.usageUpdate else { return nil }
    usage.meta = await contextBreakdown()?.meta(used: usage.used)
    return usage
  }

  /// Ends the waits for a `signalDone` that cannot come any more.
  ///
  /// - Parameter isEnded: Whether the source with this id sends no more output.
  mutating func endSignalWaits(where isEnded: (ULID) -> Bool) {
    for (signal, wait) in signalWaits where isEnded(wait.sourceId) {
      endSignalWait(signal)
    }
  }

  /// Ends each hurried wait whose source compacts now: its signal waits behind the compaction.
  private mutating func endHurriedWaits() {
    for signal in hurriedSignals {
      if let wait = signalWaits[signal], compactingSources.contains(wait.sourceId) {
        endSignalWait(signal)
      }
    }
  }

  /// Ends the wait for a signal, if a sender waits for it, and keeps the id of the signal in
  /// ``recentEndedSignals``.
  ///
  /// - Parameter signal: The id of the signal.
  private mutating func endSignalWait(_ signal: SignalID) {
    hurriedSignals.remove(signal)
    recentEndedSignals.insert(signal)
    signalWaits.removeValue(forKey: signal)?.handled.resume()
  }

  /// Ends each prompt that a `session/cancel` reached when the `signalDone`
  /// of its `cancelAll()` signal comes, and the wait for the signal.
  /// It keeps the id of the signal for a
  /// ``SessionProjector/Input/cancelSent(_:)`` or a
  /// ``SessionProjector/Input/signalAwaited(_:from:handled:)`` that comes later.
  ///
  /// - Parameter signal: The id of the signal that ended.
  private mutating func signalDone(_ signal: SignalID) async {
    endSignalWait(signal)
    if pendingCancels.remove(signal) != nil {
      await endCancelledPrompts()
    }
  }

  /// Ends each open prompt that a `session/cancel` reached, as
  /// `cancelled`. A prompt that opened after the cancel stays open.
  private mutating func endCancelledPrompts() async {
    for prompt in open.map(\.prompt) {
      if await prompt.owner.cancelRequested {
        await endPrompt(prompt.mailId, stop: .cancelled)
      }
    }
  }

  /// The handler that starts each elicitation round trip in its own task
  /// (elicitation-plan task 5).
  /// So the translation does not wait for the user.
  /// It is `nil` when no relay is wired or the source has no session.
  ///
  /// - Parameter session: The Router session that the answer goes back to.
  /// - Returns: The handler.
  private func relayHandler(
    for session: (any RoutedSession)?
  ) -> ElicitationEventHandler? {
    guard let relay, let session else {
      return nil
    }
    return { event in
      Task {
        await relay.relay(event, on: session)
      }
    }
  }

  /// The stop of `prompt` when `event` is the terminal event of its mail,
  /// or `nil` for each other event.
  ///
  /// A failed answer gives its typed error through `awaitAnswer(of:)`.
  /// The terminal is already in the ledger of the session when the event comes.
  /// So the call returns at once (task ^9xs24pn, decision G5).
  ///
  /// - Parameters:
  ///   - event: The event.
  ///   - prompt: The open prompt.
  ///   - sessionId: The id of the ACP session, for the log of a failure.
  ///   - parent: The id of the parent of the session, or `nil` for a root session.
  /// - Returns: The stop, or `nil`.
  private static func stop(
    of event: SessionEvent, ending prompt: SessionProjector.Prompt, sessionId: SessionId,
    parent: SessionId?
  ) async -> PromptStop? {
    let mailId = prompt.mailId
    switch event {
    case .answered(let answer) where answer.mailIds.contains(mailId):
      return .completed
    case .answerFailed(let failure) where failure.mailIds.contains(mailId):
      if case .cancelled = failure.reason {
        return .cancelled
      }
      do {
        _ = try await prompt.awaitAnswer(mailId)
        return .completed
      } catch {
        let stop = PromptExecution.classify(error)
        if case .failed = stop {
          PromptExecution.report(
            failure: error, sessionId: sessionId, parent: parent, modelName: prompt.modelName)
        }
        return stop
      }
    case .cancelled(let id) where id == mailId:
      return .cancelled
    case .lost(let id) where id == mailId:
      return .failed(message: "the session lost the prompt")
    default:
      return nil
    }
  }

  /// Cancels the call of each run that continues in the background and did not settle: the end
  /// of the inbox. No settlement can come after the end, so such a call must not stay
  /// `in_progress`. At an orderly shutdown the interruption filter keeps the final status out,
  /// and the call keeps its `paused` status.
  mutating func closeDetachedCalls() async {
    let open = translator.openDetachedCallIds.sorted { $0.rawValue < $1.rawValue }
    for toolCallId in open {
      await send(.toolCallUpdate(ToolCallUpdate(toolCallId: toolCallId, status: .value(.cancelled))))
    }
  }

  /// Ends each open prompt with `stop`: the end of the inbox.
  ///
  /// - Parameter stop: Why the prompts stopped.
  mutating func endOpenPrompts(stop: PromptStop) async {
    for prompt in open.map(\.prompt) {
      await endPrompt(prompt.mailId, stop: stop)
    }
  }

  /// Sends the final status of each tool call of `ending` that did not finish, in the order of
  /// the first update of each call.
  ///
  /// A call whose run continues in the background keeps its status when the answer of the prompt
  /// ended: the settlement of its run gives the final status later. When a cancel stopped the
  /// answer, Router dropped the settlement of each run of the answer, inline or in the
  /// background, so the translator closes the call of such a run with the reason of the cancel
  /// (``ACPEventTranslator/closeCancelledRun(of:)``, task ^vp86dcd).
  ///
  /// - Parameters:
  ///   - ending: The prompt that ends.
  ///   - status: The final status of a call with no open run.
  ///   - answerStopped: Whether a cancel stopped the answer of the prompt, so its terminal said
  ///     `cancelled`.
  private mutating func closeUnfinishedCalls(
    of ending: OpenPrompt, status: FoundationModelsACP.ToolCallStatus, answerStopped: Bool
  ) async {
    let kept = translator.openDetachedCallIds
    for toolCallId in await ending.toolCalls.unfinishedToolCallIds() {
      if answerStopped, let closed = translator.closeCancelledRun(of: toolCallId) {
        await send(.toolCallUpdate(closed))
      } else if !kept.contains(toolCallId) {
        await send(.toolCallUpdate(ToolCallUpdate(toolCallId: toolCallId, status: .value(status))))
      }
    }
  }

  /// Ends the open prompt of the mail `mailId` with `stop`, or does
  /// nothing when no such prompt is open.
  /// The steps are these.
  /// First, the cut and the empty checks of a completed prompt.
  /// Then the close of each tool call that did not finish.
  /// Then the generation facts of the turn (``turnUsageMessage(of:)``).
  /// Then the one `usage_update`.
  /// Then the end of the prompt in its owner (the
  /// `idle` when no other prompt is open).
  /// Last, the end work of the prompt.
  ///
  /// A call whose run continues in the background stays open when the answer of the prompt
  /// ended: the settlement of its run gives its final status later. The end of the inbox closes
  /// such a call (``closeDetachedCalls()``). A prompt whose answer a cancel stopped closes it
  /// (``closeUnfinishedCalls(of:status:answerStopped:)``).
  ///
  /// - Parameters:
  ///   - mailId: The mail of the prompt.
  ///   - stop: Why the prompt stopped.
  private mutating func endPrompt(_ mailId: MailID, stop: PromptStop) async {
    guard let index = open.firstIndex(where: { $0.prompt.mailId == mailId }) else {
      return
    }
    let ending = open.remove(at: index)
    // Router stopped the answer of the prompt only when the terminal itself says `cancelled`. An
    // answer that ended before the cancel keeps the settlements of its runs.
    let answerStopped = stop == .cancelled
    var stop = stop
    // A cancelled prompt does not always end with a cancelled terminal.
    // Model work that never checks for cancellation runs to completion.
    // The recorded request still ends the prompt as cancelled.
    if await ending.prompt.owner.cancelRequested {
      stop = .cancelled
    } else if stop == .cancelled || stop == .completed,
      await ending.prompt.owner.interruptRequested
    {
      // The shutdown of the process closed the session under the prompt. Nobody cancelled it.
      // The prompt was open when the shutdown started, so it is interrupted also when it
      // completed: the stop of the agent runs ends the wait of an open `agents` call, and the
      // model can then end its pass before the close cancels it. That end is the work of the
      // shutdown, not the end of the turn.
      stop = .interrupted
    }
    // A completed prompt must not read as a normal `end_turn` in one case.
    // The case is no output and a usage report that says zero generated tokens (task
    // ^pez780d).
    if stop == .completed, ending.tally.generatedNothing {
      stop = .noOutput
    }
    // A completed prompt whose LAST submission did not end by itself is
    // cut, not finished (tasks ^bw9qt1z, ^k51h6bb and ^7fsfw7y).
    if stop == .completed, let cut = PromptExecution.cutStop(for: ending.tally.lastFinishReason) {
      stop = cut
      PromptExecution.report(
        cut: cut, metadata: ending.tally.cutMetadata,
        changedFileCount: ending.tally.changedFileCount,
        sessionId: translator.sessionId, parent: translator.parentSessionId,
        modelName: ending.prompt.modelName)
    }
    if let status = PromptExecution.closingStatus(for: stop) {
      await closeUnfinishedCalls(of: ending, status: status, answerStopped: answerStopped)
    }
    await send(.agentMessage(Self.turnUsageMessage(of: ending)))
    if let usage = await contextUsage(of: ending.tally) {
      await send(.usageUpdate(usage))
    }
    let reason = await ending.prompt.owner.promptDidEnd(stop: stop)
    await ending.prompt.onEnd(reason)
  }

  /// The one whole-message `agent_message` that ends a turn: the
  /// generation facts of the turn in `_meta`, under
  /// ``TurnUsage/metaKey`` (task ^kv57f15).
  ///
  /// The message has the id of the last agent message of the turn, or a
  /// new id when the turn sent no agent message. It has no `content`, so the
  /// patch rules of the client keep the text of the message. A chunk cannot
  /// carry the facts, because a client appends only the content of a chunk.
  ///
  /// - Parameter ending: The prompt that ends.
  /// - Returns: The message.
  private static func turnUsageMessage(of ending: OpenPrompt) -> AgentMessage {
    let meta = ending.tally.turnUsage.meta(
      of: ending.prompt.turnModel, duration: ContinuousClock.now - ending.openedAt)
    return AgentMessage(
      messageId: ending.tally.lastAgentMessageId ?? ACPEventTranslator.makeMessageId(),
      meta: .value(meta))
  }
}

/// The first of two outcomes wins: the drain of an inbox, or its limit.
private final class DrainRace: Sendable {
  private let continuation = Mutex<CheckedContinuation<Bool, Never>?>(nil)

  /// Keeps the continuation that the winner resumes.
  func install(_ result: CheckedContinuation<Bool, Never>) {
    continuation.withLock { $0 = result }
  }

  /// Resumes the continuation with `drained`, one time only.
  func finish(_ drained: Bool) {
    let taken = continuation.withLock { state -> CheckedContinuation<Bool, Never>? in
      defer { state = nil }
      return state
    }
    taken?.resume(returning: drained)
  }
}

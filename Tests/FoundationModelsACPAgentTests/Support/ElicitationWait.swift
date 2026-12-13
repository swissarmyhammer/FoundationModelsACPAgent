import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import Testing

// MARK: - The error of a wait that ended on a failure event

/// The error of a wait that ended on a failure event before its condition
/// came (test rule T1).
///
/// Each wait of a test also ends on the event that tells that the
/// condition cannot come now: the stream ended, the session closed, or the
/// run settled. Then the wait throws this error, and the test fails at
/// once. It does not wait until its task is cancelled.
struct WaitEndedOnFailure: Error, CustomStringConvertible {
  /// The name of the condition that did not come.
  let condition: String

  /// The name of the failure event that ended the wait.
  let event: String

  /// What the wait saw, for the diagnosis of a failure that does not come again, or the empty
  /// text for no record.
  var trace: String = ""

  /// The failure message. It names the condition and the event, and it gives the trace.
  var description: String {
    let base = "the wait for \(condition) ended at \(event) before the condition came"
    return trace.isEmpty ? base : base + "\n" + trace
  }
}

// MARK: - The shared wait for a pending elicitation

/// The read and the wait for the elicitations that a session sent to the
/// client and that the client did not answer yet.
///
/// Each suite that tests an elicitation round trip uses this one wait. The
/// wait observes the session model (``ObservedValue``), thus each change of
/// the model checks the fact again, and the wait uses no clock and no poll.
///
/// Each wait also ends on a failure event (test rule T1): the close of the
/// session, and for the wait for a new elicitation, the settle of the run.
/// Then the wait throws ``WaitEndedOnFailure``.
enum ElicitationWait {
  /// The content of the accept of a question that `tools.ask.text({ message })`
  /// asks: the one string field, `answer`.
  static let acceptedContent: FoundationModelsACP.JSONValue = .object([
    "answer": .string("blue")
  ])

  /// The text that a run result holds, with no white space, when the run
  /// got the `accept` action.
  static let acceptedActionText = #""action":"accept""#

  /// The elicitations that `session` did not answer yet.
  ///
  /// - Parameter session: The session model that received the
  ///   elicitations.
  /// - Returns: The pending elicitations of the session, in arrival order.
  static func pendingElicitations(in session: SessionModel) async -> [PendingElicitation] {
    await session.pendingElicitations
  }

  /// Waits until `session` holds no pending elicitation: each client
  /// request ended, with an answer or with a cancel of the agent.
  ///
  /// The wait also ends when the session closes. When the session closed
  /// and an elicitation is still pending, the wait throws.
  ///
  /// - Parameter session: The session model that received the
  ///   elicitations.
  /// - Throws: ``WaitEndedOnFailure`` when the session closed with an
  ///   elicitation still pending, and ``ConditionWaitCancelled`` when the
  ///   test is cancelled first.
  static func waitUntilNoPendingElicitation(in session: SessionModel) async throws {
    let sessionId = session.sessionId
    let condition = "each elicitation of \(sessionId.rawValue) ends at the client"
    try await ObservedValue.wait(for: condition) {
      session.pendingElicitations.isEmpty || session.isClosed
    }
    if await !session.pendingElicitations.isEmpty {
      throw WaitEndedOnFailure(condition: condition, event: "the session closed")
    }
  }

  /// Waits until `session` holds a pending elicitation, and gives the
  /// first one.
  ///
  /// The wait also ends on two failure events (test rule T1):
  ///
  /// - The session closes.
  /// - The run settles: the session model shows the idle state after it
  ///   showed work. A state of `nil` or a state that is not idle at the
  ///   first read counts as work. An idle state at the first read is the
  ///   end of an earlier run, so it does not end the wait.
  ///
  /// When the elicitation and a failure event both came, the elicitation
  /// wins.
  ///
  /// - Parameters:
  ///   - session: The session model that receives the elicitations.
  ///   - settlesToTolerate: How many settles of the run pass before the wait fails. The default
  ///     is none. A snippet that opens a question answers with the pending envelope at once, so
  ///     the run settles one time before the question reaches the client: the wait for it
  ///     tolerates that one settle.
  ///   - sourceLocation: The line a failed read is reported at.
  /// - Returns: The first pending elicitation of the session.
  /// - Throws: ``WaitEndedOnFailure`` when the session closed or the run
  ///   settled first, and ``ConditionWaitCancelled`` when the test is
  ///   cancelled first.
  static func firstPendingElicitation(
    in session: SessionModel, toleratingSettles settlesToTolerate: Int = 0,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async throws -> PendingElicitation {
    let sessionId = session.sessionId
    let condition = "an elicitation of \(sessionId.rawValue) reaches the client"
    let settle = await RunSettleWatch(settlesToTolerate: settlesToTolerate)
    try await ObservedValue.wait(for: condition) {
      !session.pendingElicitations.isEmpty || session.isClosed || settle.settled(session.agentState)
    }
    if let first = await pendingElicitations(in: session).first {
      return first
    }
    let event = await session.isClosed ? "the session closed" : "the run settled"
    throw WaitEndedOnFailure(condition: condition, event: event)
  }

  /// Waits for the end of the prompt of `session`, and declines each
  /// question that the agent asks the client while it waits.
  ///
  /// A turn that asks a question does not end before the client answers it.
  /// So a test that waits only for the idle update hangs on a question that
  /// it does not expect. This wait answers each question, so the turn ends
  /// and the test reads what the agent asked.
  ///
  /// The wait also ends when the session closes (test rule T1).
  ///
  /// - Parameters:
  ///   - session: The session model that receives the questions.
  ///   - collector: The collector that gets the updates of the prompt.
  /// - Throws: ``WaitEndedOnFailure`` when the session closed before the
  ///   prompt ended, and ``ConditionWaitCancelled`` when the test is
  ///   cancelled first.
  static func declineEachQuestionUntilIdle(
    of session: SessionModel, in collector: UpdateCollector
  ) async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { _ = try await ScriptedPromptFixture.waitForIdle(collector) }
      group.addTask { try await declineEachQuestion(of: session) }
      try await group.next()
      group.cancelAll()
    }
  }

  /// Declines each question that `session` receives, until the session
  /// closes or the task is cancelled.
  ///
  /// - Parameter session: The session model that receives the questions.
  /// - Throws: ``WaitEndedOnFailure`` when the session closed, and
  ///   ``ConditionWaitCancelled`` when the task is cancelled.
  private static func declineEachQuestion(of session: SessionModel) async throws {
    let sessionId = session.sessionId
    let condition = "a question of \(sessionId.rawValue) reaches the client"
    while true {
      try await ObservedValue.wait(for: condition) {
        !session.pendingElicitations.isEmpty || session.isClosed
      }
      guard let question = await pendingElicitations(in: session).first else {
        throw WaitEndedOnFailure(condition: condition, event: "the session closed")
      }
      await MainActor.run { session.declineElicitation(question.id) }
    }
  }

  /// Waits until the first child of `root` holds a pending elicitation, and
  /// gives that child.
  ///
  /// The wait also ends on the failure events of
  /// ``firstPendingElicitation(in:sourceLocation:)`` (test rule T1): the
  /// root session closes, the child session closes, or the run of the child
  /// settles with no question. Thus a question that does not come fails the
  /// test at once, and the test does not hang.
  ///
  /// - Parameter root: The session model of the root session.
  /// - Returns: The model of the child that holds the question.
  /// - Throws: ``WaitEndedOnFailure`` when a session closed or the child run
  ///   settled first, and ``ConditionWaitCancelled`` when the test is
  ///   cancelled first.
  static func firstChildHoldingAQuestion(of root: SessionModel) async throws -> SessionModel {
    let condition = "a child of \(root.sessionId.rawValue) holds a question"
    let settle = await RunSettleWatch()
    try await ObservedValue.wait(for: condition) {
      guard let child = root.children.first else {
        return root.isClosed
      }
      return !child.pendingElicitations.isEmpty || child.isClosed || root.isClosed
        || settle.settled(child.agentState)
    }
    if let child = await root.children.first, await !child.pendingElicitations.isEmpty {
      return child
    }
    throw WaitEndedOnFailure(
      condition: condition, event: "a session closed or the child run settled")
  }
}

/// Finds the settle of a run in the reads of the state of a session model:
/// an idle state after a state of work.
@MainActor
final class RunSettleWatch {
  /// How far the reads of the watch came.
  private enum ReadProgress {
    /// No read came.
    case unread

    /// Reads came, and each one showed an idle state.
    case idleOnly

    /// A read showed work: a state of `nil`, or a state that is not idle.
    case sawWork
  }

  /// How far the reads came.
  private var progress = ReadProgress.unread

  /// How many settles of the run the watch lets pass before it reports one.
  private let settlesToTolerate: Int

  /// How many settles the watch saw while it tolerated them.
  private var toleratedSettles = 0

  /// Makes a watch with no read.
  ///
  /// - Parameter settlesToTolerate: How many settles pass before the watch reports one. A call
  ///   that answers with the pending envelope settles the run once, and its question comes in the
  ///   run that goes on with the result mail, so a wait for that question tolerates one settle.
  init(settlesToTolerate: Int = 0) {
    self.settlesToTolerate = settlesToTolerate
  }

  /// Reads one state of the session model.
  ///
  /// - Parameter state: The state of the agent that the model shows now.
  /// - Returns: `true` when `state` is idle and an earlier read, or this
  ///   read as the first one, showed work.
  func settled(_ state: StateUpdate?) -> Bool {
    let isIdle: Bool
    if case .idle = state {
      isIdle = true
    } else {
      isIdle = false
    }
    if progress == .unread {
      progress = isIdle ? .idleOnly : .sawWork
      return false
    }
    if !isIdle {
      progress = .sawWork
      return false
    }
    guard progress == .sawWork else { return false }
    guard toleratedSettles < settlesToTolerate else { return true }
    // A tolerated settle counts once: the next one needs new work first.
    toleratedSettles += 1
    progress = .idleOnly
    return false
  }
}

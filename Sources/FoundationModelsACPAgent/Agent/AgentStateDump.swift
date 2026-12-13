import Foundation
import FoundationModelsRouter

extension RoutedACPAgent {
  /// A text that names the state of each session of this agent: what a test that does not end
  /// prints. Per session it gives the state of the ledger (the reported state, the open prompts,
  /// the working sources, the open questions, the list of the work that runs apart), the queued
  /// mail of the Router session, and its open questions.
  ///
  /// The reads wait on the actors of the sessions. A session whose actor is busy gives no line,
  /// so the caller must not wait for this call without a limit.
  ///
  /// - Returns: The text, one block for each session.
  @_spi(Testing) public func stateDump() async -> String {
    let lead = await stateLead()
    return lead + "\ndetails:\n" + (await stateDetails())
  }

  /// The first lines of ``stateDump()``: that the agent is made and answers (the init is done),
  /// the number of sessions that `session/new` made, and the reported status and the open
  /// questions of each session. A reader of a hung test sees there, before any detail, whether
  /// the start finished and whether a question is open.
  ///
  /// - Returns: The lead lines.
  @_spi(Testing) public func stateLead() async -> String {
    let entries = sessions.map { ($0.key, $0.value) }.sorted(by: { $0.0.rawValue < $1.0.rawValue })
    var lines = [
      "init: done (the agent exists and answers); session/new: finished for \(entries.count) session(s)"
    ]
    for (id, entry) in entries {
      lines.append("session \(id.rawValue): " + (await entry.stateLedger.leadDescription()))
    }
    return lines.joined(separator: "\n")
  }

  /// The details of ``stateDump()``, one block for each session.
  ///
  /// - Returns: The text.
  @_spi(Testing) public func stateDetails() async -> String {
    let entries = sessions.map { ($0.key, $0.value) }
    var blocks: [String] = []
    for (id, entry) in entries.sorted(by: { $0.0.rawValue < $1.0.rawValue }) {
      let ledger = await entry.stateLedger.stateDescription()
      let queue = await entry.session.mailQueueDepth()
      let pending = await entry.session.pendingMessages()
      let questions = await entry.session.openElicitationIds()
      blocks.append(
        "session \(id.rawValue)\n  ledger: \(ledger)\n  queued mail: \(queue.waiting) "
          + "\(queue.depthByKind)\n  pending messages: \(pending.map { String(describing: $0) })\n"
          + "  open questions of the run plane: \(questions)")
    }
    return blocks.isEmpty ? "no session" : blocks.joined(separator: "\n")
  }
}

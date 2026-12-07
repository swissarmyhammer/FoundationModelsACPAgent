import Foundation
import FoundationModelsACP
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The pair of each entry of a retained history with its updates (``EntryUpdates``), and the
/// merge, the fork and the mail delivery over it.
///
/// The history of today gives one update for each entry. Thus these tests make the updates: the
/// entry of a terminal has zero, one or more updates.
struct EntryUpdatesTests {
  // MARK: - Fixtures

  /// The updates that make the entry of a terminal.
  enum TerminalReplay: CaseIterable {
    /// No update.
    case none

    /// One update with all of the output.
    case snapshot

    /// One update with the command, then one update for each chunk of the output.
    case chunks

    /// The updates of the terminal with an id.
    ///
    /// - Parameter id: The id of the terminal.
    /// - Returns: The updates, in order.
    func updates(of id: TerminalId) -> [SessionUpdate] {
      let chunks = ["one ", "two"].map { Data($0.utf8) }
      let command = PatchField.value("print")
      switch self {
      case .none:
        return []
      case .snapshot:
        let output = TerminalOutput(data: Data(chunks.joined()).base64EncodedString())
        return [
          .terminalUpdate(TerminalUpdate(terminalId: id, command: command, output: .value(output)))
        ]
      case .chunks:
        return [.terminalUpdate(TerminalUpdate(terminalId: id, command: command))]
          + chunks.map { bytes in
            .terminalOutputChunk(
              TerminalOutputChunk(data: bytes.base64EncodedString(), terminalId: id))
          }
      }
    }
  }

  /// The mail of the first user message.
  private static let firstMail = MailID()

  /// The mail of the second user message.
  private static let secondMail = MailID()

  /// The first terminal.
  private static let firstTerminal = TerminalId(rawValue: "terminal-1")

  /// The second terminal.
  private static let secondTerminal = TerminalId(rawValue: "terminal-2")

  /// The tool call of the order of the model.
  private static let toolCall = SessionUpdate.toolCallUpdate(
    ToolCallUpdate(toolCallId: ToolCallId(rawValue: "call-1"), status: .value(.completed)))

  /// The thought of the order of the model.
  private static let thought = SessionUpdate.agentThought(
    AgentThought(
      messageId: MessageId(rawValue: "thought-1"),
      content: .value([.text(TextContent(text: "A thought."))])))

  /// The agent message of the second turn.
  private static let answer = SessionUpdate.agentMessage(
    AgentMessage(
      messageId: MessageId(rawValue: "answer-1"),
      content: .value([.text(TextContent(text: "An answer."))])))

  /// The user message of a mail.
  ///
  /// - Parameter mail: The mail.
  /// - Returns: The update.
  private static func userMessage(_ mail: MailID) -> SessionUpdate {
    .userMessage(
      UserMessage(
        messageId: MessageId(rawValue: mail.description),
        content: .value([.text(TextContent(text: "A prompt."))])))
  }

  /// The record of a delivered mail that starts an answer of its own, in a batch of its own.
  ///
  /// - Parameter mail: The mail.
  /// - Returns: The update of the record.
  private static func delivered(_ mail: MailID) -> SessionUpdate {
    MailDeliveryRecord.delivered(mail: mail, batch: mail, answer: mail).update
  }

  /// The record of the end of the answer that a mail started.
  ///
  /// - Parameter mail: The mail.
  /// - Returns: The update of the record.
  private static func answerEnded(_ mail: MailID) -> SessionUpdate {
    MailDeliveryRecord.answerEnded(answer: mail).update
  }

  /// The entries that a transcript holds, paired with the updates of the transcript. The entry of
  /// each terminal is there also when the transcript gives no update for it.
  ///
  /// - Parameters:
  ///   - replay: The updates of each terminal.
  ///   - transcript: Makes the updates of the transcript from the updates of its terminals.
  /// - Returns: The pairs.
  private static func pairs(
    _ replay: TerminalReplay, in transcript: (TerminalReplay) -> [SessionUpdate]
  ) -> [EntryUpdates] {
    EntryUpdates.pairs(
      of: SessionMergeEngine(replaying: transcript(.snapshot)).entries, with: transcript(replay))
  }

  // MARK: - The pair

  /// Each entry gets its own updates, also the records after the terminal, which have no wire id.
  @Test(arguments: TerminalReplay.allCases)
  func eachEntryGetsItsOwnUpdates(replay: TerminalReplay) {
    let pairs = Self.pairs(replay) { replay in
      [Self.userMessage(Self.firstMail)] + replay.updates(of: Self.firstTerminal)
        + [Self.delivered(Self.firstMail), Self.answer, Self.answerEnded(Self.firstMail)]
    }

    #expect(
      pairs.map(\.updates) == [
        [Self.userMessage(Self.firstMail)], replay.updates(of: Self.firstTerminal),
        [Self.delivered(Self.firstMail)], [Self.answer], [Self.answerEnded(Self.firstMail)],
      ])
  }

  /// The updates of an entry do not need to be one after the other.
  @Test func anEntryGetsAnUpdateThatComesAfterAnotherEntry() {
    let chunks = TerminalReplay.chunks.updates(of: Self.firstTerminal)
    let updates = chunks.dropLast() + [Self.answer] + chunks.suffix(1)

    let pairs = EntryUpdates.pairs(
      of: SessionMergeEngine(replaying: updates).entries, with: Array(updates))

    #expect(pairs.map(\.updates) == [chunks, [Self.answer]])
  }

  /// The pairs of a history hold each update of its transcript, in order.
  @Test func thePairsOfAHistoryHoldItsTranscript() {
    let history = SessionMergeEngine(
      replaying: [Self.userMessage(Self.firstMail), Self.delivered(Self.firstMail), Self.thought]
        + TerminalReplay.chunks.updates(of: Self.firstTerminal)
        + [Self.toolCall, Self.answer, Self.answerEnded(Self.firstMail)])

    #expect(history.entryUpdates.map(\.entry) == history.entries)
    #expect(history.entryUpdates.flatMap(\.updates) == history.transcriptUpdates)
  }

  /// The updates of one entry are all of its updates: a resume sends them for a listed terminal.
  @Test(arguments: TerminalReplay.allCases)
  func theUpdatesOfATerminalAreAllOfItsUpdates(replay: TerminalReplay) {
    let pairs = Self.pairs(replay) { replay in
      [Self.answer] + replay.updates(of: Self.firstTerminal) + [Self.toolCall]
    }

    #expect(
      pairs.updates(of: .terminal(Self.firstTerminal)) == replay.updates(of: Self.firstTerminal))
  }

  // MARK: - The merge

  /// The order of the model moves the thought before the tool call, and the terminal between them
  /// keeps its place and its updates.
  @Test(arguments: TerminalReplay.allCases)
  func theOrderOfTheModelKeepsTheUpdatesOfATerminal(replay: TerminalReplay) {
    let file = Self.pairs(replay) { replay in
      [Self.userMessage(Self.firstMail), Self.toolCall] + replay.updates(of: Self.firstTerminal)
        + [Self.thought, Self.answer]
    }
    let journal = SessionMergeEngine(
      replaying: [Self.userMessage(Self.firstMail), Self.thought, Self.toolCall, Self.answer])

    let ordered = RecordedHistoryMerge.inModelOrder(file, journal: journal.entries)

    #expect(
      ordered.flatMap(\.updates)
        == [Self.userMessage(Self.firstMail), Self.thought]
        + replay.updates(of: Self.firstTerminal) + [Self.toolCall, Self.answer])
  }

  /// A missing turn after a turn with a terminal has exactly its own updates.
  @Test(arguments: TerminalReplay.allCases)
  func aMissingTurnHasItsOwnUpdates(replay: TerminalReplay) {
    let journal = Self.pairs(replay) { replay in
      [Self.userMessage(Self.firstMail)] + replay.updates(of: Self.firstTerminal)
        + [Self.userMessage(Self.secondMail)] + replay.updates(of: Self.secondTerminal)
        + [Self.answer]
    }
    let file = SessionMergeEngine(replaying: [Self.userMessage(Self.firstMail)])

    let missing = RecordedHistoryMerge.missingTurns(
      of: file.entries, in: journal,
      mailMessageIds: Set(
        [Self.firstMail, Self.secondMail].map { MessageId(rawValue: $0.description) }))

    #expect(
      missing
        == [Self.userMessage(Self.secondMail)] + replay.updates(of: Self.secondTerminal)
        + [Self.answer])
  }

  // MARK: - The fork

  /// A fork before the second turn copies each update of the terminal of the first turn, and no
  /// update of the second turn. The user message moves to its delivery.
  @Test(arguments: TerminalReplay.allCases)
  func aForkCopiesTheUpdatesOfItsEntries(replay: TerminalReplay) throws {
    let source = Self.pairs(replay) { replay in
      [Self.userMessage(Self.firstMail)] + replay.updates(of: Self.firstTerminal)
        + [
          Self.delivered(Self.firstMail), Self.answerEnded(Self.firstMail),
          Self.userMessage(Self.secondMail), Self.delivered(Self.secondMail), Self.answer,
        ]
    }
    let end = try #require(
      source.firstIndex {
        $0.entry.id == .userMessage(MessageId(rawValue: Self.secondMail.description))
      })

    #expect(
      source.forkCopy(endingAt: end)
        == replay.updates(of: Self.firstTerminal)
        + [
          Self.userMessage(Self.firstMail), Self.delivered(Self.firstMail),
          Self.answerEnded(Self.firstMail),
        ])
  }

  // MARK: - The mail delivery

  /// The delivery of a mail comes after its user message, and the end of its answer comes after
  /// each update of the terminal of the answer.
  @Test(arguments: TerminalReplay.allCases)
  func theDeliveryRecordsComeAroundTheUpdatesOfTheirTurn(replay: TerminalReplay) {
    let earlier = Self.pairs(replay) { replay in
      [Self.userMessage(Self.firstMail)] + replay.updates(of: Self.firstTerminal)
        + [Self.userMessage(Self.secondMail), Self.answer]
    }

    #expect(
      earlier.withEarlierBuildDeliveryRecords()
        == [Self.userMessage(Self.firstMail), Self.delivered(Self.firstMail)]
        + replay.updates(of: Self.firstTerminal)
        + [
          Self.answerEnded(Self.firstMail), Self.userMessage(Self.secondMail),
          Self.delivered(Self.secondMail), Self.answer, Self.answerEnded(Self.secondMail),
        ])
  }

  // MARK: - The replay of a tree

  /// Each update of the `agents` call that ended a child gives the child, also an update that does
  /// not hold the final status. Thus the history of the child goes out before the call.
  @Test func anUpdateWithNoStatusOfAFinalCallGivesItsChild() throws {
    let child = SessionId(rawValue: "child")
    let call = ToolCallId(rawValue: "agents-call")
    let link = try SAH.AgentRun(sessionId: child).inject(into: nil)
    let parent = ReplayedSession(
      sessionId: SessionId(rawValue: "parent"),
      history: SessionMergeEngine(replaying: [
        .toolCallUpdate(
          ToolCallUpdate(toolCallId: call, status: .value(.completed), meta: .value(link)))
      ]),
      children: [
        ReplayedSession(sessionId: child, history: SessionMergeEngine(), children: [])
      ])

    let ended = parent.child(endedBy: .toolCallUpdate(ToolCallUpdate(toolCallId: call)))

    #expect(ended?.sessionId == child)
  }
}

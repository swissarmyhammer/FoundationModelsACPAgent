import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The retained history of a session (ACP schema-v2.0.0-alpha.7): the file
/// that keeps it beside the transcript, the replay that `session/resume`
/// sends from it, and the write at the end of each prompt.
@Suite(.closesHarnesses) struct SessionHistoryTests {
  // MARK: - Constants

  /// The id of the user message in the sample history.
  private static let userMessageId = MessageId(rawValue: "user-message-1")

  /// The id of the agent message in the sample history.
  private static let agentMessageId = MessageId(rawValue: "agent-message-1")

  /// The id of the tool call in the sample history.
  private static let toolCallId = ToolCallId(rawValue: "tool-call-1")

  /// The program name of the tool call in the sample history.
  private static let toolName = "runCode"

  /// The context size of the usage report in the sample history.
  private static let contextSize = 4096

  /// The used tokens of the usage report in the sample history.
  private static let usedTokens = 512

  /// The title of the session information in the sample history.
  private static let sessionTitle = "A sample session"

  /// The name of the one command in the sample history.
  private static let commandName = "help"

  // MARK: - Fixtures

  /// The sample update stream: a user message, an agent message in two
  /// chunks, a tool call, a usage report, the session information, a
  /// command list, and an idle state.
  private static let sampleUpdates: [SessionUpdate] = [
    .userMessage(
      UserMessage(messageId: userMessageId, content: .value([.text(TextContent(text: "Question"))]))
    ),
    .agentMessageChunk(
      ContentChunk(content: .text(TextContent(text: "Ans")), messageId: agentMessageId)),
    .agentMessageChunk(
      ContentChunk(content: .text(TextContent(text: "wer")), messageId: agentMessageId)),
    .toolCallUpdate(
      ToolCallUpdate(
        toolCallId: toolCallId, name: .value(toolName), status: .value(.completed),
        title: .value(toolName))),
    .usageUpdate(UsageUpdate(size: contextSize, used: usedTokens)),
    .sessionInfoUpdate(SessionInfoUpdate(title: .value(sessionTitle))),
    .availableCommandsUpdate(
      AvailableCommandsUpdate(
        availableCommands: [
          .command(Command(description: "Lists the commands.", name: commandName))
        ])),
    .stateUpdate(.idle(IdleStateUpdate(stopReason: .endTurn))),
  ]

  /// The merged history of ``sampleUpdates``.
  private static var sampleHistory: SessionMergeEngine {
    SessionMergeEngine(replaying: sampleUpdates)
  }

  // MARK: - The history file

  /// A history that the agent writes reads back as the same history: the
  /// same entries, with the same ids, and the same session state.
  @Test func aWrittenHistoryReadsBackWithTheSameEntriesAndIds() throws {
    let directory = makeResolvedDirectory(label: "SessionHistoryTests-roundtrip")

    try SessionHistoryFile.write(Self.sampleHistory, in: directory)
    let read = try #require(try SessionHistoryFile.read(from: directory))

    #expect(read == Self.sampleHistory)
    #expect(
      read.entries.map(\.id) == [
        .userMessage(Self.userMessageId), .agentMessage(Self.agentMessageId),
        .toolCall(Self.toolCallId),
      ])
  }

  /// A history whose terminal output file is missing does not replace the stored history. The
  /// write throws, and the file keeps the good output: the engine gives a line of text in place
  /// of output that it cannot read, and a write of that line loses the output.
  @Test func aMissingTerminalOutputFileDoesNotReplaceTheStoredHistory() throws {
    let directory = makeResolvedDirectory(label: "SessionHistoryTests-missing-output")
    let outputFolder = makeResolvedDirectory(label: "SessionHistoryTests-terminal-output")
    let terminalId = TerminalId(rawValue: "terminal-1")
    let chunks = ["one", "two"].map { text in
      SessionUpdate.terminalOutputChunk(
        TerminalOutputChunk(data: Data(text.utf8).base64EncodedString(), terminalId: terminalId))
    }
    let history = SessionMergeEngine(replaying: chunks) { _ in
      let url = outputFolder.appendingPathComponent(UUID().uuidString, isDirectory: false)
      try Data().write(to: url, options: .withoutOverwriting)
      return url
    }
    try SessionHistoryFile.write(history, in: directory)
    let stored = try Data(contentsOf: SessionHistoryFile.url(in: directory))
    try FileManager.default.removeItem(at: outputFolder)

    #expect(throws: POSIXError.self) { try SessionHistoryFile.write(history, in: directory) }
    #expect(try Data(contentsOf: SessionHistoryFile.url(in: directory)) == stored)
  }

  /// The output of a terminal in zero, one or more chunks, with or without an exit status.
  struct TerminalCase: Sendable, CustomTestStringConvertible {
    /// The chunks of the output, in order.
    let chunks: [String]

    /// The exit code, or `nil` for a terminal that did not exit.
    let exitCode: Int?

    var testDescription: String { "\(chunks.count) chunks, exit \(exitCode.map(String.init) ?? "none")" }
  }

  /// The cases of ``aTerminalKeepsItsWholeOutputThroughTheFileAndAReplay(_:)``.
  static let terminalCases: [TerminalCase] = [[], ["one"], ["one", "two", "three"]].flatMap { chunks in
    [nil, 0].map { TerminalCase(chunks: chunks, exitCode: $0) }
  }

  /// The output and the exit status of the one terminal of a history.
  ///
  /// - Parameter history: The history.
  /// - Returns: The output bytes and the exit status.
  private static func terminal(in history: SessionMergeEngine) throws
    -> (output: Data, exit: PatchField<TerminalExitStatus>)
  {
    for entry in history.entries {
      if case .terminal(_, let terminal) = entry.kind {
        return (try terminal.output.data(), terminal.exitStatus)
      }
    }
    Issue.record("The history holds no terminal.")
    return (Data(), .unchanged)
  }

  /// A terminal keeps its whole output, in order and one time, and its exit status, through the
  /// history file (a resume and a fork read it) and through a replay to a client, also a second
  /// replay of the same updates.
  @Test(arguments: terminalCases)
  func aTerminalKeepsItsWholeOutputThroughTheFileAndAReplay(_ terminalCase: TerminalCase) throws {
    let directory = makeResolvedDirectory(label: "SessionHistoryTests-terminal")
    let terminalId = TerminalId(rawValue: "terminal-1")
    let exit = terminalCase.exitCode.map { PatchField.value(TerminalExitStatus(exitCode: $0)) }
    let updates =
      [SessionUpdate.terminalUpdate(TerminalUpdate(terminalId: terminalId, command: .value("ls")))]
      + terminalCase.chunks.map { text in
        .terminalOutputChunk(
          TerminalOutputChunk(data: Data(text.utf8).base64EncodedString(), terminalId: terminalId))
      }
      + (exit.map { [.terminalUpdate(TerminalUpdate(terminalId: terminalId, exitStatus: $0))] } ?? [])
    let expected = (output: Data(terminalCase.chunks.joined().utf8), exit: exit ?? .unchanged)

    try SessionHistoryFile.write(SessionMergeEngine(replaying: updates), in: directory)
    let read = try #require(try SessionHistoryFile.read(from: directory))
    let replay = read.replayedTranscriptUpdates
    let replayed = [
      try Self.terminal(in: read), try Self.terminal(in: SessionMergeEngine(replaying: replay)),
      try Self.terminal(in: SessionMergeEngine(replaying: replay + replay)),
    ]

    #expect(replayed.map(\.output) == Array(repeating: expected.output, count: 3))
    #expect(replayed.map(\.exit) == Array(repeating: expected.exit, count: 3))
  }

  /// A session directory with no history file holds no history. A session
  /// that an earlier build recorded has no file.
  @Test func aDirectoryWithNoHistoryFileHoldsNoHistory() throws {
    let directory = makeResolvedDirectory(label: "SessionHistoryTests-absent")

    #expect(try SessionHistoryFile.read(from: directory) == nil)
  }

  // MARK: - The replay

  /// The replay from the start sends the full retained history. Each transcript entry goes out as
  /// one whole update with its id. Then each state field that has a value goes out. The retained
  /// `state_update` and the retained `session_info_update` do not go out. They are a past state.
  /// The current ones go out after the replay.
  @Test func theReplayFromTheStartSendsTheFullHistory() {
    let replay = Self.sampleHistory.replayUpdates(from: .start)

    #expect(
      replay.map(\.kind) == [
        .userMessage, .agentMessage, .toolCallUpdate, .availableCommandsUpdate, .usageUpdate,
      ])
    #expect(
      ReplayedMessage.replayed(in: replay) == [
        ReplayedMessage(kind: .user, id: Self.userMessageId.rawValue, text: "Question"),
        ReplayedMessage(kind: .agent, id: Self.agentMessageId.rawValue, text: "Answer"),
      ])
  }

  // MARK: - The write at the end of a prompt

  /// The end of a prompt writes the history beside the transcript, so a
  /// new process can resume the session with the same ids. The history
  /// holds the user message with the id that the prompt response named.
  @Test
  func theEndOfAPromptWritesTheHistoryWithTheUserMessageOfTheResponse() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta("Hello."), .endPass], label: "SessionHistoryTests-prompt-end")
    let response = try await ScriptedPromptFixture.runPrompt(on: fixture, text: "Say hello")
      .response
    let entry = try #require(await fixture.harness.agent.sessions[fixture.sessionId])
    await fixture.close()

    let written = try #require(try SessionHistoryFile.read(from: entry.transcriptDirectory))
    #expect(written.entry(withID: .userMessage(response.messageId)) != nil)
  }
}

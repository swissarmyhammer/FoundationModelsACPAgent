import FoundationModels
import FoundationModelsACP
import Testing

@testable import FoundationModelsACPAgent

/// The model transcript of an imported session (D209, Q83): ``ImportedTranscript`` makes a
/// FoundationModels `Transcript` from the updates of an `ACPImport` reader. Each user message
/// is a prompt, the agent messages of a turn are one response, each tool call is a short text
/// in the response with its diff as a unified diff, and the transcript holds no thought and no
/// image data.
@Suite struct ImportedTranscriptTests {
  // MARK: - Constants

  /// The text of the user message of each fixture.
  private static let question = "Fix the test."

  /// The id of the tool call of each fixture.
  private static let callID = "call-1"

  /// The title of the tool call of each fixture.
  private static let callTitle = "Bash: swift test"

  /// The size of the output of a tool call that the transcript keeps, in bytes.
  private static let outputLimit = 4096

  /// The path of the file of each edit fixture.
  private static let editedPath = "/work/Sources/App.swift"

  /// The title of the tool call of each edit fixture, as the Claude Code reader writes it.
  private static let editTitle = "Edit: \(editedPath)"

  /// The first line of the response of each edit fixture.
  private static let editHeader = "response: Tool \(editTitle): completed\n"

  // MARK: - Fixtures

  /// A text update of a user message.
  ///
  /// - Parameters:
  ///   - text: The text.
  ///   - messageID: The id of the message.
  /// - Returns: The update.
  private static func user(_ text: String, messageID: String = "u-1") -> SessionUpdate {
    .userMessageChunk(
      ContentChunk(content: .text(TextContent(text: text)), messageId: MessageId(rawValue: messageID)))
  }

  /// A text update of an agent message.
  ///
  /// - Parameters:
  ///   - text: The text.
  ///   - messageID: The id of the message.
  /// - Returns: The update.
  private static func agent(_ text: String, messageID: String = "a-1") -> SessionUpdate {
    .agentMessageChunk(
      ContentChunk(content: .text(TextContent(text: text)), messageId: MessageId(rawValue: messageID)))
  }

  /// The updates of one tool call that ends: its start, its output and its status.
  ///
  /// - Parameters:
  ///   - output: The text output of the call.
  ///   - status: The end status of the call.
  /// - Returns: The updates.
  private static func toolCall(output: String, status: ToolCallStatus = .completed)
    -> [SessionUpdate]
  {
    let id = ToolCallId(rawValue: callID)
    return [
      .toolCallUpdate(
        ToolCallUpdate(
          toolCallId: id, kind: .value(.execute), status: .value(.pending),
          title: .value(callTitle))),
      .toolCallContentChunk(
        ToolCallContentChunk(
          content: .content(Content(content: .text(TextContent(text: output)))), toolCallId: id)),
      .toolCallUpdate(ToolCallUpdate(toolCallId: id, status: .value(status))),
    ]
  }

  /// The updates of one edit that ends: its start with a diff, its text output and its status.
  /// The shape is the shape of the `ACPImport` readers (FoundationModelsACP 6c676b1): the diff is
  /// in the content of the start, and the output is a content chunk after it.
  ///
  /// - Parameters:
  ///   - diff: The diff of the edit.
  ///   - output: The text output of the call.
  /// - Returns: The updates.
  private static func edit(_ diff: Diff, output: String = "The file was changed.") -> [SessionUpdate] {
    let id = ToolCallId(rawValue: callID)
    return [
      .toolCallUpdate(
        ToolCallUpdate(
          toolCallId: id, content: .value([.diff(diff)]), kind: .value(.edit),
          status: .value(.pending), title: .value(editTitle))),
      .toolCallContentChunk(
        ToolCallContentChunk(
          content: .content(Content(content: .text(TextContent(text: output)))), toolCallId: id)),
      .toolCallUpdate(ToolCallUpdate(toolCallId: id, status: .value(.completed))),
    ]
  }

  /// A diff of the Codex reader: the text of an `apply_patch` call.
  ///
  /// - Parameter patch: The text of the patch.
  /// - Returns: The diff.
  private static func applyPatch(_ patch: String) -> Diff {
    Diff(
      changes: [DiffChange(operation: .modify(DiffPathChange(path: AbsolutePath(rawValue: editedPath))))],
      patch: DiffPatch(format: .unknown("apply_patch"), text: patch))
  }

  /// The text of the transcript of a session whose one tool call is an edit with a diff.
  ///
  /// - Parameter diff: The diff of the edit.
  /// - Returns: The text of the response.
  private static func responseOfEdit(_ diff: Diff) -> String? {
    ImportedTranscriptReading.texts(
      of: ImportedTranscript.make(from: [user(question)] + edit(diff))
    ).last
  }

  // MARK: - Tests

  @Test("a user message is a prompt, and the agent messages of its turn are one response")
  func aTurnIsAPromptAndAResponse() {
    let transcript = ImportedTranscript.make(
      from: [Self.user(Self.question), Self.agent("I look"), Self.agent(" at it.")])

    #expect(
      ImportedTranscriptReading.texts(of: transcript) == ["prompt: \(Self.question)", "response: I look at it."])
  }

  @Test("two agent messages of one turn are two paragraphs of one response")
  func twoAgentMessagesAreTwoParagraphs() {
    let transcript = ImportedTranscript.make(
      from: [
        Self.user(Self.question), Self.agent("First.", messageID: "a-1"),
        Self.agent("Second.", messageID: "a-2"),
      ])

    #expect(
      ImportedTranscriptReading.texts(of: transcript) == ["prompt: \(Self.question)", "response: First.\n\nSecond."])
  }

  @Test("a tool call is a short text in the response: its title, its status and its output")
  func aToolCallIsAShortText() {
    let transcript = ImportedTranscript.make(
      from: [Self.user(Self.question)] + Self.toolCall(output: "All tests passed."))

    #expect(
      ImportedTranscriptReading.texts(of: transcript) == [
        "prompt: \(Self.question)",
        "response: Tool \(Self.callTitle): completed\nAll tests passed.",
      ])
  }

  @Test("the output of a tool call is cut at 4 KB, and the cut has a mark with the two sizes")
  func theOutputOfAToolCallIsCutWithAMark() {
    let transcript = ImportedTranscript.make(
      from: [Self.user(Self.question)]
        + Self.toolCall(output: String(repeating: "x", count: Self.outputLimit * 2)))

    let header = "response: Tool \(Self.callTitle): completed\n"
    #expect(
      ImportedTranscriptReading.texts(of: transcript).last
        == header + String(repeating: "x", count: Self.outputLimit)
        + "… [truncated: 4096 of 8192 bytes]")
  }

  @Test("the mark of a cut gives the kept size of a text whose characters have more than one byte")
  func theMarkGivesTheKeptSizeOfWideCharacters() {
    // Each character has 3 bytes: 1365 characters have 4095 bytes, and the next one does not fit.
    let transcript = ImportedTranscript.make(
      from: [Self.user(Self.question)] + Self.toolCall(output: String(repeating: "€", count: 2000)))

    #expect(
      ImportedTranscriptReading.texts(of: transcript).last
        == "response: Tool \(Self.callTitle): completed\n" + String(repeating: "€", count: 1365)
        + "… [truncated: 4095 of 6000 bytes]")
  }

  @Test("an output of exactly 4 KB has no mark")
  func anOutputAtTheLimitHasNoMark() {
    let output = String(repeating: "x", count: Self.outputLimit)

    let transcript = ImportedTranscript.make(
      from: [Self.user(Self.question)] + Self.toolCall(output: output))

    #expect(
      ImportedTranscriptReading.texts(of: transcript).last
        == "response: Tool \(Self.callTitle): completed\n" + output)
  }

  @Test("a thought of the agent is not in the transcript")
  func aThoughtIsNotInTheTranscript() {
    let thought = SessionUpdate.agentThoughtChunk(
      ContentChunk(content: .text(TextContent(text: "secret plan")), messageId: MessageId(rawValue: "t-1")))

    let transcript = ImportedTranscript.make(
      from: [Self.user(Self.question), thought, Self.agent("Done.")])

    #expect(ImportedTranscriptReading.texts(of: transcript) == ["prompt: \(Self.question)", "response: Done."])
  }

  @Test("an image is one line with its type")
  func anImageIsOneLineWithItsType() {
    let image = SessionUpdate.userMessageChunk(
      ContentChunk(
        content: .image(ImageContent(data: "AAAA", mimeType: MediaType(rawValue: "image/png"))),
        messageId: MessageId(rawValue: "u-1")))

    let transcript = ImportedTranscript.make(from: [Self.user(Self.question), image])

    #expect(
      ImportedTranscriptReading.texts(of: transcript) == ["prompt: \(Self.question)\n[image: image/png]"])
  }

  @Test("the diff of a Claude Code edit is in the text of its tool call, before its output")
  func theDiffOfAClaudeCodeEditIsInTheToolCall() {
    let diff = Diff(
      changes: [DiffChange(operation: .modify(DiffPathChange(path: AbsolutePath(rawValue: Self.editedPath))))],
      patch: DiffPatch(
        format: .gitPatch,
        text: "--- a\(Self.editedPath)\n+++ b\(Self.editedPath)\n@@\n-let a = 1\n+let a = 2\n"))

    #expect(
      Self.responseOfEdit(diff)
        == Self.editHeader + "--- a/work/Sources/App.swift\n+++ b/work/Sources/App.swift\n@@\n-let a = 1\n+let a = 2\n"
        + "The file was changed.")
  }

  @Test("the update of a file in a Codex patch is a unified diff with its path")
  func theUpdateOfACodexPatchIsUnified() {
    let diff = Self.applyPatch(
      "*** Begin Patch\n*** Update File: Sources/App.swift\n@@ struct App\n-let a = 1\n+let a = 2\n*** End Patch\n")

    #expect(
      Self.responseOfEdit(diff)
        == Self.editHeader + "--- Sources/App.swift\n+++ Sources/App.swift\n@@ struct App\n-let a = 1\n+let a = 2\n"
        + "The file was changed.")
  }

  @Test("the new file of a Codex patch is a unified diff from /dev/null")
  func theNewFileOfACodexPatchIsUnified() {
    let diff = Self.applyPatch("*** Begin Patch\n*** Add File: Sources/New.swift\n+let b = 3\n*** End Patch")

    #expect(
      Self.responseOfEdit(diff)
        == Self.editHeader + "--- /dev/null\n+++ Sources/New.swift\n+let b = 3\nThe file was changed.")
  }

  @Test("the removed file of a Codex patch is a unified diff to /dev/null")
  func theRemovedFileOfACodexPatchIsUnified() {
    let diff = Self.applyPatch("*** Begin Patch\n*** Delete File: Sources/Old.swift\n*** End Patch")

    #expect(
      Self.responseOfEdit(diff)
        == Self.editHeader + "--- Sources/Old.swift\n+++ /dev/null\nThe file was changed.")
  }

  @Test("the moved file of a Codex patch is a unified diff from the old path to the new path")
  func theMovedFileOfACodexPatchIsUnified() {
    let diff = Self.applyPatch(
      "*** Begin Patch\n*** Update File: Sources/App.swift\n*** Move to: Sources/Main.swift\n@@\n-a\n+b\n*** End Patch")

    #expect(
      Self.responseOfEdit(diff)
        == Self.editHeader + "--- Sources/App.swift\n+++ Sources/Main.swift\n@@\n-a\n+b\nThe file was changed.")
  }

  @Test("the end-of-file line of a Codex patch is not in the unified diff")
  func theEndOfFileLineOfACodexPatchIsNotInTheDiff() {
    let diff = Self.applyPatch(
      "*** Begin Patch\n*** Update File: Sources/App.swift\n@@\n-a\n+b\n*** End of File\n*** End Patch")

    #expect(
      Self.responseOfEdit(diff)
        == Self.editHeader + "--- Sources/App.swift\n+++ Sources/App.swift\n@@\n-a\n+b\nThe file was changed.")
  }

  @Test("a diff and an output of a tool call are cut together at 4 KB, with the mark of the cut")
  func aDiffAndAnOutputAreCutTogether() {
    let added = "+" + String(repeating: "x", count: Self.outputLimit * 2)
    let diff = Self.applyPatch("*** Add File: Sources/New.swift\n" + added)
    let unified = "--- /dev/null\n+++ Sources/New.swift\n" + added + "\nThe file was changed."

    #expect(
      Self.responseOfEdit(diff)
        == Self.editHeader + String(unified.prefix(Self.outputLimit))
        + "… [truncated: \(Self.outputLimit) of \(unified.utf8.count) bytes]")
  }
}

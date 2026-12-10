import FoundationModels
import FoundationModelsACP
import Testing

@testable import FoundationModelsACPAgent

/// The diff of an edit in the model transcript of an imported session (D209, Q83): the
/// `ACPImport` readers give the diff of an edit as a git patch (FoundationModelsACP 463a98c), and
/// ``ImportedTranscript`` puts that patch as it is in the text of the tool call, before its output.
/// Each test reads records of a session file with the real reader, so the golden is the form that
/// the reader gives.
@Suite struct ImportedTranscriptDiffTests {
  // MARK: - Constants

  /// The text of the user message of each fixture.
  private static let question = "Fix the test."

  /// The id of the tool call of each fixture.
  private static let callID = "call-1"

  /// The working folder of each fixture session.
  private static let folder = "/work"

  /// The path of the file of the Claude Code edit.
  private static let editedPath = "/work/Sources/App.swift"

  /// The output of the Claude Code edit.
  private static let editOutput = "The file was changed."

  /// The start of the response of each Codex fixture: the reader gives no output of the call,
  /// thus the call stays pending.
  private static let patchHeader = "response: Tool apply_patch: pending\n"

  /// The size of the content of a tool call that the transcript keeps, in bytes.
  private static let outputLimit = 4096

  // MARK: - Fixtures

  /// The response of a Claude Code session whose one tool call is an `Edit` with an output.
  ///
  /// - Returns: The text of the response.
  /// - Throws: The error of the read.
  private static func claudeCodeEditResponse() throws -> String? {
    let edit: [String: Any] = [
      "type": "tool_use", "id": callID, "name": "Edit",
      "input": ["file_path": editedPath, "old_string": "let a = 1", "new_string": "let a = 2"],
    ]
    let result: [String: Any] = ["type": "tool_result", "tool_use_id": callID, "content": editOutput]
    let updates = try SessionRecordReading.claudeCodeUpdates(of: [
      claudeCodeRecord("user", uuid: "u-1", message: ["role": "user", "content": question]),
      claudeCodeRecord("assistant", uuid: "a-1", message: ["id": "m-1", "role": "assistant", "content": [edit]]),
      claudeCodeRecord("user", uuid: "u-2", message: ["role": "user", "content": [result]]),
    ])
    return ImportedTranscriptReading.texts(of: ImportedTranscript.make(from: updates)).last
  }

  /// One record of a Claude Code session file.
  ///
  /// - Parameters:
  ///   - type: The type of the record.
  ///   - uuid: The id of the record.
  ///   - message: The message of the record.
  /// - Returns: The record.
  private static func claudeCodeRecord(_ type: String, uuid: String, message: [String: Any])
    -> [String: Any]
  {
    ["type": type, "uuid": uuid, "sessionId": "s-1", "cwd": folder, "message": message]
  }

  /// The response of a Codex session whose one tool call is an `apply_patch` call.
  ///
  /// - Parameter patch: The text of the `apply_patch` call.
  /// - Returns: The text of the response.
  /// - Throws: The error of the read.
  private static func codexPatchResponse(_ patch: String) throws -> String? {
    let prompt: [String: Any] = [
      "type": "message", "role": "user", "content": [["type": "input_text", "text": question]],
    ]
    let call: [String: Any] = [
      "type": "custom_tool_call", "name": "apply_patch", "input": patch, "call_id": callID,
    ]
    let updates = try SessionRecordReading.codexUpdates(of: [
      ["type": "session_meta", "payload": ["id": "s-1", "cwd": folder]],
      ["type": "response_item", "payload": prompt],
      ["type": "response_item", "payload": call],
    ])
    return ImportedTranscriptReading.texts(of: ImportedTranscript.make(from: updates)).last
  }

  // MARK: - Tests

  @Test("the git patch of a Claude Code edit is in the text of its tool call, before its output")
  func theGitPatchOfAClaudeCodeEditIsInTheToolCall() throws {
    #expect(
      try Self.claudeCodeEditResponse()
        == "response: Tool Edit: /work/Sources/App.swift: completed\n"
        + "diff --git /work/Sources/App.swift /work/Sources/App.swift\n"
        + "--- /work/Sources/App.swift\n+++ /work/Sources/App.swift\n@@\n-let a = 1\n+let a = 2\n"
        + "The file was changed.")
  }

  @Test("the git patch of an updated file of a Codex patch is in the text of its tool call")
  func theGitPatchOfACodexUpdateIsInTheToolCall() throws {
    let patch =
      "*** Begin Patch\n*** Update File: Sources/App.swift\n@@ struct App\n-let a = 1\n+let a = 2\n*** End Patch\n"

    #expect(
      try Self.codexPatchResponse(patch)
        == Self.patchHeader + "diff --git /work/Sources/App.swift /work/Sources/App.swift\n"
        + "--- /work/Sources/App.swift\n+++ /work/Sources/App.swift\n@@ struct App\n-let a = 1\n+let a = 2")
  }

  @Test("the git patch of a new file of a Codex patch is in the text of its tool call")
  func theGitPatchOfACodexNewFileIsInTheToolCall() throws {
    let patch = "*** Begin Patch\n*** Add File: Sources/New.swift\n+let b = 3\n*** End Patch\n"

    #expect(
      try Self.codexPatchResponse(patch)
        == Self.patchHeader + "diff --git /work/Sources/New.swift /work/Sources/New.swift\n"
        + "--- /dev/null\n+++ /work/Sources/New.swift\n@@ -0,0 +1,1 @@\n+let b = 3")
  }

  @Test("the git patch of a removed file of a Codex patch is in the text of its tool call")
  func theGitPatchOfACodexRemovedFileIsInTheToolCall() throws {
    let patch = "*** Begin Patch\n*** Delete File: Sources/Old.swift\n*** End Patch\n"

    #expect(
      try Self.codexPatchResponse(patch)
        == Self.patchHeader + "diff --git /work/Sources/Old.swift /work/Sources/Old.swift\n"
        + "--- /work/Sources/Old.swift\n+++ /dev/null")
  }

  @Test("the git patch of a moved file of a Codex patch is in the text of its tool call")
  func theGitPatchOfACodexMoveIsInTheToolCall() throws {
    let patch =
      "*** Begin Patch\n*** Update File: Sources/App.swift\n*** Move to: Sources/Main.swift\n@@\n-a\n+b\n*** End Patch\n"

    #expect(
      try Self.codexPatchResponse(patch)
        == Self.patchHeader + "diff --git /work/Sources/App.swift /work/Sources/Main.swift\n"
        + "rename from /work/Sources/App.swift\nrename to /work/Sources/Main.swift\n"
        + "--- /work/Sources/App.swift\n+++ /work/Sources/Main.swift\n@@\n-a\n+b")
  }

  @Test("an apply_patch text that the Codex reader cannot read is in the text of its tool call")
  func anUnreadableCodexPatchIsInTheToolCall() throws {
    let patch = "*** Add File: Sources/New.swift\n+let b = 3\n"

    #expect(try Self.codexPatchResponse(patch) == Self.patchHeader + patch)
  }

  @Test("the git patch of a tool call is cut at 4 KB, with the mark of the cut")
  func theGitPatchOfAToolCallIsCutWithAMark() throws {
    let added = "+" + String(repeating: "x", count: Self.outputLimit * 2)
    let diff =
      "diff --git /work/Sources/New.swift /work/Sources/New.swift\n--- /dev/null\n"
      + "+++ /work/Sources/New.swift\n@@ -0,0 +1,1 @@\n" + added

    #expect(
      try Self.codexPatchResponse("*** Begin Patch\n*** Add File: Sources/New.swift\n\(added)\n*** End Patch\n")
        == Self.patchHeader + String(diff.prefix(Self.outputLimit))
        + "… [truncated: \(Self.outputLimit) of \(diff.utf8.count) bytes]")
  }
}

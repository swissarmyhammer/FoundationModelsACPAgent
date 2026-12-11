import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// A session whose root `AGENT.md` is there but cannot be read gets the
/// coded error, and never the default agent (card ^bzk6xe7). The rule holds
/// for a new session and for a resumed one.
@Suite(.closesHarnesses) struct SessionAgentResolutionUnreadableTests {
  /// The prefix of the directory labels of this suite.
  private static let label = "SessionAgentResolutionUnreadableTests"

  /// The `name` key of the root `AGENT.md` of the working directory.
  private static let folderAgentName = "folder"

  /// A new session in a folder whose `AGENT.md` cannot be read is refused
  /// with the coded error.
  @Test(arguments: UnreadableForm.allCases)
  func aNewSessionWithAnUnreadableAgentFileIsRefused(form: UnreadableForm) async throws {
    let label = "\(Self.label)-new"
    let workingDirectory = makeResolvedDirectory(label: label)
    try AgentFolderFixture.writeAgent(named: Self.folderAgentName, in: workingDirectory)
    try form.apply(to: workingDirectory)
    let agent = try await AgentClientHarness.makeInitializedAgent(label: label)

    let error = await #expect(throws: RequestError.self) {
      try await agent.newSession(AgentClientHarness.makeNewSessionRequest(cwd: workingDirectory))
    }

    #expect(jsonObject(of: error?.data)?["code"] == .string(RequestError.unreadableSessionAgentCode))
  }

  /// A resume of a session whose `AGENT.md` cannot be read now is refused
  /// with the coded error.
  @Test(arguments: UnreadableForm.allCases)
  func aResumeWithAnUnreadableAgentFileIsRefused(form: UnreadableForm) async throws {
    let label = "\(Self.label)-resume"
    let workingDirectory = makeResolvedDirectory(label: label)
    try AgentFolderFixture.writeAgent(named: Self.folderAgentName, in: workingDirectory)
    let resume = try await ResumeSessionFixture.make(
      label: label, workingDirectory: workingDirectory)
    try await resume.runPrompt("one prompt before the resume")
    _ = try await resume.fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: resume.fixture.sessionId))
    try form.apply(to: workingDirectory)

    let error = await #expect(throws: RequestError.self) {
      try await resume.fixture.harness.connection.resumeSession(resume.makeResumeRequest())
    }

    #expect(jsonObject(of: error?.data)?["code"] == .string(RequestError.unreadableSessionAgentCode))
    await resume.fixture.close()
  }
}

/// A way in which an `AGENT.md` is there but cannot be read.
enum UnreadableForm: CaseIterable, Sendable {
  /// The process has no permission to read the file.
  case noPermission

  /// The bytes of the file are not UTF-8 text.
  case invalidUTF8

  /// A sync engine keeps the file away: the folder holds only its
  /// placeholder.
  case placeholder

  /// The permissions of a file that no process can read.
  private static let noAccess = 0o000

  /// Bytes that are not UTF-8: the first byte starts a character of two
  /// bytes, and the second byte cannot continue it.
  private static let notUTF8 = Data([0xC3, 0x28])

  /// The name of the placeholder that iCloud keeps for an `AGENT.md`.
  private static let placeholderName = ".\(AgentFolderFixture.documentName).icloud"

  /// Makes the `AGENT.md` of `folder` unreadable in this way.
  ///
  /// - Parameter folder: The folder, which holds a readable `AGENT.md`.
  /// - Throws: The error of the file change.
  func apply(to folder: URL) throws {
    let file = folder.appendingPathComponent(AgentFolderFixture.documentName)
    switch self {
    case .noPermission:
      try FileManager.default.setAttributes(
        [.posixPermissions: Self.noAccess], ofItemAtPath: file.path)
    case .invalidUTF8:
      try Self.notUTF8.write(to: file)
    case .placeholder:
      try FileManager.default.moveItem(
        at: file, to: folder.appendingPathComponent(Self.placeholderName))
    }
  }
}

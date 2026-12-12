import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing
import ULID

@testable import FoundationModelsACPAgent

/// The local folder of each session for the large outputs of its tools (card ^zdqfmvf). The
/// folder is `<local>/projects/<project key>/tool-output/<session ULID>/`. It is not in the
/// recording root, because that root can be in a project folder in git or in a synced folder.
@Suite(.closesHarnesses) struct ToolOutputFolderTests {
  /// The name of the folder that holds the output folders of the sessions of a project.
  private static let folderName = "tool-output"

  /// The name of the file that a test plants in an output folder.
  private static let plantedFileName = "output.txt"

  /// The text of the planted file.
  private static let plantedText = "large output"

  /// Makes a home in throwaway folders.
  ///
  /// - Parameter label: The label of the folders.
  /// - Returns: The home.
  private static func makeHome(label: String) -> AgentHome {
    .makeCustom(
      synced: makeResolvedDirectory(label: "ToolOutputFolderTests-\(label)-synced"),
      local: makeResolvedDirectory(label: "ToolOutputFolderTests-\(label)-local"),
      projects: makeResolvedDirectory(label: "ToolOutputFolderTests-\(label)-projects"))
  }

  /// Makes the folder and one file in it, as a tool does.
  ///
  /// - Parameter folder: The output folder of a session.
  /// - Throws: Whatever the file system throws.
  private static func plant(in folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(plantedText.utf8).write(to: folder.appendingPathComponent(plantedFileName))
  }

  /// The folder of a session is in the state folder of its project, under the id of the session.
  @Test
  func theFolderIsInTheStateFolderOfTheProjectUnderTheSessionId() {
    let home = Self.makeHome(label: "path")
    let project = makeResolvedDirectory(label: "ToolOutputFolderTests-path-repo")
    let session = ULID()

    let folder = home.toolOutputDirectory(of: project, session: session)

    #expect(
      folder
        == home.projectStateDirectory(of: project)
        .appendingPathComponent(Self.folderName, isDirectory: true)
        .appendingPathComponent(session.ulidString, isDirectory: true))
  }

  /// The function for the Router gives the same folder as the home does.
  @Test
  func theRouterFunctionGivesTheFolderOfTheHome() {
    let home = Self.makeHome(label: "router")
    let project = makeResolvedDirectory(label: "ToolOutputFolderTests-router-repo")
    let session = ULID()

    #expect(
      home.toolOutputFolder(session, project)
        == home.toolOutputDirectory(of: project, session: session))
  }

  /// Empty Trash removes the output folder of the deleted session, also when the session is not
  /// open, and it leaves the output folder of another session.
  @Test
  func emptyTrashRemovesOnlyTheOutputFolderOfTheDeletedSession() async throws {
    let resume = try await ResumeSessionFixture.make(label: "ToolOutputFolderTests-delete")
    let fixture = resume.fixture
    let agent = fixture.harness.agent
    let deleted = try #require(ULID(ulidString: fixture.sessionId.rawValue))
    let deletedFolder = agent.home.toolOutputDirectory(of: fixture.cwd, session: deleted)
    let otherFolder = agent.home.toolOutputDirectory(of: fixture.cwd, session: ULID())
    try Self.plant(in: deletedFolder)
    try Self.plant(in: otherFolder)
    _ = try await fixture.harness.connection.deleteSession(
      DeleteSessionRequest(sessionId: fixture.sessionId))

    _ = try await fixture.harness.connection.emptyTrash(
      SAH.Trash.EmptyTrashRequest(sessionIds: [fixture.sessionId]))

    #expect(!FileManager.default.fileExists(atPath: deletedFolder.path))
    #expect(FileManager.default.fileExists(atPath: otherFolder.path))
    await fixture.close()
  }
}

import Darwin
import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

/// Proves that the test folders of one account are not the test folders of another account of
/// the same Mac: the root in `/private/tmp` holds the user id.
@Suite("The test folders of a process")
struct TestRunFolderTests {
  @Test("the root in /private/tmp holds the user id, and the folder of this process is in it")
  func rootHoldsTheUserID() {
    #expect(TestRunFolder.parent.path == "/private/tmp/acpa-tests-\(getuid())")
    #expect(TestRunFolder.current.deletingLastPathComponent().path == TestRunFolder.parent.path)
    #expect(TestRunFolder.current.lastPathComponent == String(getpid()))
  }

  @Test("a resolved directory is in the folder of this process")
  func resolvedDirectoryIsInTheFolderOfThisProcess() {
    let directory = makeResolvedDirectory(label: "TestRunFolderTests")
    defer { try? FileManager.default.removeItem(at: directory) }

    #expect(directory.path.hasPrefix(TestRunFolder.parent.path + "/"))
    #expect(FileManager.default.fileExists(atPath: directory.path))
  }
}

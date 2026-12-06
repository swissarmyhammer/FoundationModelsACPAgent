import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The read of the recorded events of one session: ``TranscriptEvent/recorded(by:under:)``.
///
/// Each fixture session is a real recorded session, made through `makeRecordedProjectFixture`,
/// because `TranscriptEvent` has no public init.
@Suite struct TranscriptEventSessionReadTests {
  /// Makes a fresh directory for one run and returns its URL.
  ///
  /// - Parameter label: The part of the folder name that tells the directories of a run apart.
  /// - Returns: The directory.
  /// - Throws: Whatever the directory creation throws.
  private static func makeTemporaryDirectory(label: String) throws -> URL {
    let directory = TestRunFolder.temporary
      .appendingPathComponent(
        "TranscriptEventSessionReadTests-\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }

  @Test("recorded(by:under:) keeps only the events of the session it names")
  func recordedKeepsOnlyTheEventsOfOneSession() async throws {
    let workingDirectory = try Self.makeTemporaryDirectory(label: "project")
    let cacheDirectory = try Self.makeTemporaryDirectory(label: "cache")
    let root = try Self.makeTemporaryDirectory(label: "root")
    defer {
      for directory in [workingDirectory, cacheDirectory, root] {
        try? FileManager.default.removeItem(at: directory)
      }
    }
    let fixture = try await makeRecordedProjectFixture(
      workingDirectory: workingDirectory, cacheDirectory: cacheDirectory, recordingRoot: root)
    let id = try await fixture.makeRecordedSession(prompts: ["this session"])
    _ = try await fixture.makeRecordedSession(prompts: ["other session"])

    let events = try TranscriptEvent.recorded(by: id, under: root)

    #expect(Set(events.map(\.sessionId)) == [id])
  }
}

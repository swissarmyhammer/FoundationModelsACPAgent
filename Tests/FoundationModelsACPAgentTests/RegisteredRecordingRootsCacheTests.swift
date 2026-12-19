import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The resolution of the recording roots of the project store reads the settings of a project
/// only when they can have changed (``RegisteredRecordingRoots/resolve(in:)``).
///
/// The transcript search, the session directory, Empty Trash and the snapshot inventory read the
/// roots again and again, and the project store of a home holds each project that ever had a
/// session. A full settings load of each project at each read held the CPU for minutes in a long
/// run, so a read with no settings change since the last one reads no settings.
@Suite(.closesHarnesses) struct RegisteredRecordingRootsCacheTests {
  /// A settings store over new folders, with `count` registered projects.
  ///
  /// - Parameters:
  ///   - label: The prefix of the folders.
  ///   - count: The count of the projects.
  /// - Returns: The store and the projects.
  /// - Throws: The error of the folders or of the project store.
  private static func store(label: String, count: Int) throws -> (SettingsStore, [URL]) {
    let settingsFolders = try SettingsFoldersFixture.make(label: "\(label)-settings")
    let store = SettingsStore(settingsFolders: settingsFolders, secretStore: InMemorySecretStore())
    HarnessRegistry.current?.endAfterTheTest(store)
    let projects = (0..<count).map { makeResolvedDirectory(label: "\(label)-project-\($0)") }
    let projectStore = ProjectStore(directory: RegisteredRecordingRoots.projectsDirectory(of: store))
    for project in projects {
      try projectStore.register(workingDirectory: project)
    }
    return (store, projects)
  }

  /// A second read with no settings change gives the same roots and loads no settings.
  @Test func aSecondReadWithNoChangeLoadsNoSettings() async throws {
    let (store, projects) = try Self.store(label: "RegisteredRecordingRootsCache-again", count: 3)

    let first = await RegisteredRecordingRoots.resolve(in: store)
    let loadsBefore = store.recordingRootCache.settingsLoads
    let second = await RegisteredRecordingRoots.resolve(in: store)

    #expect(first.roots.count == projects.count)
    #expect(second.roots == first.roots)
    #expect(store.recordingRootCache.settingsLoads == loadsBefore)
  }

  /// A settings change makes the next read load the settings of each project again, because the
  /// change can move a recording root.
  @Test func aSettingsChangeLoadsTheSettingsAgain() async throws {
    let (store, projects) = try Self.store(label: "RegisteredRecordingRootsCache-change", count: 2)
    _ = await RegisteredRecordingRoots.resolve(in: store)
    let loadsBefore = store.recordingRootCache.settingsLoads

    try await store.set(.string("large"), at: ["profile"], level: .user)
    _ = await RegisteredRecordingRoots.resolve(in: store)

    #expect(store.recordingRootCache.settingsLoads == loadsBefore + projects.count)
  }

  /// A project that the store registers after a read gets its root at the next read.
  @Test func aNewProjectGetsItsRootAtTheNextRead() async throws {
    let (store, _) = try Self.store(label: "RegisteredRecordingRootsCache-new", count: 1)
    let first = await RegisteredRecordingRoots.resolve(in: store)

    try ProjectStore(directory: RegisteredRecordingRoots.projectsDirectory(of: store))
      .register(workingDirectory: makeResolvedDirectory(label: "RegisteredRecordingRootsCache-new-2"))
    let second = await RegisteredRecordingRoots.resolve(in: store)

    #expect(second.roots.count == first.roots.count + 1)
  }
}

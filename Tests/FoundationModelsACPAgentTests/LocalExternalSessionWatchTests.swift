import FolderWatch
import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The watch of ``LocalExternalSessionFileSystem`` goes through a ``FolderWatcher`` (card
/// ^6494zkf): the index of external sessions has no FSEvents stream and no latency of its own.
@Suite struct LocalExternalSessionWatchTests {
  /// The name of the file that the test writes.
  private static let fileName = "session.jsonl"

  /// A write in a watched folder gives the path of the file to the change action.
  ///
  /// The first batch of a folder is the proof of its stream: it names the folder. The test
  /// writes the file after that batch, and waits for the batch that names the file.
  @Test
  func aWriteInAWatchedFolderGivesItsPathToTheChangeAction() async throws {
    let folder = makeResolvedDirectory(label: "LocalExternalSessionWatchTests")
    let watcher = FolderWatcher()
    let fileSystem = LocalExternalSessionFileSystem(folderWatcher: watcher)
    let (batches, input) = AsyncStream.makeStream(of: [URL].self)
    let watch = try #require(await fileSystem.watch([folder]) { input.yield($0) })
    var isProven = false
    var isFileSeen = false

    try await TestWait.guarding("the stream loop over batch in batches") {
      for await batch in batches {
        if !isProven {
          isProven = batch.contains { $0.lastPathComponent == folder.lastPathComponent }
          if isProven {
            try Data("{}".utf8).write(to: folder.appendingPathComponent(Self.fileName))
          }
        } else if batch.contains(where: { $0.lastPathComponent == Self.fileName }) {
          isFileSeen = true
          break
        }
      }
    }

    #expect(isFileSeen)
    watch.stop()
    await watcher.stop()
  }

  /// A list of folders that do not exist gives no watch.
  @Test
  func foldersThatDoNotExistGiveNoWatch() async {
    let folder = makeResolvedDirectory(label: "LocalExternalSessionWatchTests-none")
      .appendingPathComponent("missing", isDirectory: true)
    let watcher = FolderWatcher()
    let fileSystem = LocalExternalSessionFileSystem(folderWatcher: watcher)

    let watch = await fileSystem.watch([folder]) { _ in }

    #expect(watch == nil)
    await watcher.stop()
  }
}

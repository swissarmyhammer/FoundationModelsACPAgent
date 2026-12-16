import FolderWatch
import FolderWatchTestSupport
import Foundation
import FoundationModelsACPAgentTestSupport
import Synchronization
import Testing

/// The wait for the end of the folder watches of a test
/// (``HarnessRegistry/waitUntilUnwatched(_:on:sourceLocation:kept:)``). A stop can return before
/// its watch ended, so the wait must take a watch that ends late, and it must still fail a test
/// whose watch never ends.
@Suite struct WatchEndWaitTests {
  /// The prefix of the folders of this suite.
  private static let label = "WatchEndWaitTests"

  /// The deadline of the wait for a watch that never ends. SOURCE: none is needed for its size:
  /// the watch of the test never ends by itself, so any value ends the wait.
  private static let shortDeadline = Duration.milliseconds(100)

  /// A watch that ends after the first read of the watched folders does not fail the test, and
  /// the wait returns after its end. The first read itself starts the stop, so the watch always
  /// runs when the wait begins.
  @Test func aWatchThatEndsLateFailsNothing() async throws {
    let watcher = FolderWatcher(events: GivenFolderEvents(), clock: GivenClock())
    let watched = try await watcher.watch(makeResolvedDirectory(label: "\(Self.label)-late"))
    let isFirstRead = Mutex(true)

    await HarnessRegistry.waitUntilUnwatched("the late stop", on: watcher) {
      let folders = Array(watcher.states.keys)
      if isFirstRead.withLock({ isFirst in defer { isFirst = false }; return isFirst }) {
        Task { await watched.stop() }
      }
      return folders
    }

    #expect(watcher.states.isEmpty)
  }

  /// A watch that never ends fails the test at the deadline, and the failure names its folder.
  @Test func aWatchThatNeverEndsFailsWithItsFolder() async throws {
    let watcher = FolderWatcher(events: GivenFolderEvents(), clock: GivenClock())
    let folder = makeResolvedDirectory(label: "\(Self.label)-leak")
    let watched = try await watcher.watch(folder)

    await withKnownIssue {
      // The wait cancels its task at the deadline, so it runs in a task of its own.
      await Task {
        await TestWait.withDeadline(Self.shortDeadline) {
          await HarnessRegistry.waitUntilUnwatched("the leak", on: watcher) {
            Array(watcher.states.keys)
          }
        }
      }.value
    } matching: { issue in
      issue.description.contains(folder.lastPathComponent)
    }
    await watched.stop()
  }

  /// A wait whose task something other than the deadline cancels, with a folder still watched,
  /// fails the test and names the folder: it does not return in silence.
  @Test func aWaitThatIsCancelledWithAFolderStillWatchedFailsWithItsFolder() async throws {
    let watcher = FolderWatcher(events: GivenFolderEvents(), clock: GivenClock())
    let folder = makeResolvedDirectory(label: "\(Self.label)-cancelled")
    let watched = try await watcher.watch(folder)

    await withKnownIssue {
      let wait = Task {
        await HarnessRegistry.waitUntilUnwatched("the cancelled wait", on: watcher) {
          Array(watcher.states.keys)
        }
      }
      wait.cancel()
      await wait.value
    } matching: { issue in
      issue.description.contains(folder.lastPathComponent)
        && issue.description.contains("ended before its deadline")
    }
    await watched.stop()
  }
}

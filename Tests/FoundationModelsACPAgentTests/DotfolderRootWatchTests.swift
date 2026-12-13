import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The watch of one layer root (``DotfolderRootWatch``) on the one folder watcher of the process
/// (``HostFolderWatcher/shared``, card ^qytf60q).
///
/// The settings store, the profile store and the library watches each hold such watches. When an
/// owner goes without a stop, the release of its watch must stop the watch of the folder: the
/// process has one watcher, and a watch that stays is on it until the process ends.
///
/// The reader task of the watch stops the watch of the folder, and then it ends. Its end releases
/// the action of the watch, and the release of the action ends the stream of the changes that the
/// test reads (``ReaderEnd``). Thus the test waits for that end with no clock.
@Suite(.closesHarnesses) struct DotfolderRootWatchTests {
  /// The prefix of the folders of each test of this suite.
  private static let label = "DotfolderRootWatchTests"

  /// Holds a watch, so that the test chooses the time of its release: the test keeps no other
  /// reference to the watch.
  private final class Holder {
    /// The watch, or `nil` before the start and after the release.
    var watch: DotfolderRootWatch?
  }

  /// Ends the stream of the changes of a watch when the action of the watch is released: the
  /// action holds the only reference.
  private final class ReaderEnd: Sendable {
    /// The end of the stream of the changes.
    let continuation: AsyncStream<Void>.Continuation

    /// Makes the end of a stream.
    ///
    /// - Parameter continuation: The end of the stream of the changes.
    init(_ continuation: AsyncStream<Void>.Continuation) {
      self.continuation = continuation
    }

    /// Ends the stream.
    deinit {
      continuation.finish()
    }
  }

  /// The release of a started watch stops the watch of its root.
  @Test func theReleaseOfAWatchStopsTheWatchOfItsRoot() async {
    let root = makeResolvedDirectory(label: "\(Self.label)-release")
    let holder = Holder()
    var changes = Self.startWatch(of: root, in: holder).makeAsyncIterator()
    _ = await changes.nextWithDeadline("the next element of changes")

    holder.watch = nil
    await Self.waitForTheEnd(of: &changes)

    #expect(HarnessRegistry.watchedFolders(under: [root]).isEmpty)
  }

  /// A cancel of a started watch stops the watch of its root.
  @Test func theCancelOfAWatchStopsTheWatchOfItsRoot() async {
    let root = makeResolvedDirectory(label: "\(Self.label)-cancel")
    let holder = Holder()
    var changes = Self.startWatch(of: root, in: holder).makeAsyncIterator()
    _ = await changes.nextWithDeadline("the next element of changes")

    holder.watch?.cancel()
    await Self.waitForTheEnd(of: &changes)

    #expect(HarnessRegistry.watchedFolders(under: [root]).isEmpty)
  }

  /// A watch names its owner from its init, thus the leak check names the owner of a folder
  /// whose watch still starts (card ^h3netq2). The stop of the watch removes the owner.
  @Test func aWatchNamesItsOwnerFromItsStartToItsStop() async throws {
    let root = makeResolvedDirectory(label: "\(Self.label)-owner")
    let holder = Holder()
    _ = Self.startWatch(of: root, in: holder)
    let watch = try #require(holder.watch)

    let ownersAtStart = HostWatchOwners.owners(of: root)
    await watch.stop()

    #expect(ownersAtStart == [WatchOwner.settingsLevel.rawValue])
    #expect(HostWatchOwners.owners(of: root).isEmpty)
  }

  /// Starts a watch of `root` on the shared watcher, and gives it to `holder`.
  ///
  /// - Parameters:
  ///   - root: The layer root.
  ///   - holder: The holder that gets the watch.
  /// - Returns: A stream that gets one element for each change of the watch, and ends when the
  ///   reader task of the watch ended. The first change comes when the folder becomes live:
  ///   FolderWatch then asks for a read of the whole layer. Thus after the first element, the
  ///   watch of the folder started.
  private static func startWatch(of root: URL, in holder: Holder) -> AsyncStream<Void> {
    let (changes, continuation) = AsyncStream<Void>.makeStream()
    let end = ReaderEnd(continuation)
    holder.watch = DotfolderRootWatch(
      root: root, source: .user, service: HostDotfolderWatch.shared, owner: .settingsLevel
    ) {
      end.continuation.yield()
    }
    return changes
  }

  /// Reads the changes of a watch until their stream ends: the reader task of the watch ended.
  ///
  /// - Parameter changes: The iterator of the changes.
  private static func waitForTheEnd(of changes: inout AsyncStream<Void>.Iterator) async {
    while await changes.nextWithDeadline("the next element of changes") != nil {}
  }
}

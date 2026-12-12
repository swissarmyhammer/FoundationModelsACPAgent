import FolderWatch
import FolderWatchTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The one dotfolder watch service of the process (card `^qytf60q`).
@Suite struct HostDotfolderWatchTests {
  /// The folder watcher of the process gives the one service of the process.
  @Test func theWatcherOfTheProcessGivesTheOneService() {
    #expect(HostDotfolderWatch.service(over: HostFolderWatcher.shared) === HostDotfolderWatch.shared)
  }

  /// Another watcher, for example a watcher over fake events, gives a service of its own.
  @Test func anotherWatcherGivesAServiceOfItsOwn() {
    let watcher = QuietFolderWatcher.make()

    #expect(HostDotfolderWatch.service(over: watcher) !== HostDotfolderWatch.shared)
  }
}

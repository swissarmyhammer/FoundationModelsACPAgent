import FolderWatch
import Foundation
import FoundationModelsACPAgentTestSupport

@testable import FoundationModelsACPAgent

extension RoutedACPAgent {
  /// Waits until the watches that the agent starts in the background at its start are on
  /// `watcher`: the user level of the settings store and of the profile store, which the models
  /// endpoint starts in tasks of its own.
  ///
  /// The agent keeps these two watches until its shutdown. A test that reads the watched folders
  /// before its sessions, to compare with the folders after them, calls it first: else one of the
  /// two can come after the read, and the test takes it for a watch that a session left.
  ///
  /// - Parameter watcher: The folder watcher of the agent.
  func waitForStartWatches(on watcher: FolderWatcher) async {
    await modelsEndpoint.waitForWatchStart()
    let folders = [
      settingsStore.settingsFolders.userConfigurationLayer.root,
      modelsEndpoint.engine.profileStore.layers.folder(of: .user),
    ].compactMap { $0?.canonicalPath }
    _ = await TestWait.first(
      of: watcher.stateChanges(), "the watches of the start of the agent: \(folders)"
    ) { states in
      let watched = Set(states.keys.map(\.canonicalPath))
      return folders.allSatisfy(watched.contains)
    }
  }
}

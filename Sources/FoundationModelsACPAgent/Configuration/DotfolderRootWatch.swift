import Foundation
import FoundationModelsExtras

/// The watch of one folder of the settings through the dotfolder watch service of the host (card
/// `^qytf60q`): the root of a settings level, of a `profiles` folder, or of a library domain.
///
/// The watch makes a stack of one layer whose root is the folder, and calls
/// `DotfolderStacking/watch(with:)` on it. Thus each store of this package watches through the one
/// folder watcher of the process, as Skills, Rules, Marketplaces and Agents do. A folder that does
/// not exist yet is watched too: its creation gives a change that reads the whole layer.
///
/// The watch starts in its init and runs until ``stop()``, ``cancel()``, or the release of its last
/// reference. It holds the stack watch in one task only, and the task stops the stack watch at
/// its end. The task holds no reference to this object, thus the release of this object cancels
/// the task: the process has one folder watcher, and a watch whose owner went without a stop would
/// stay on it for the life of the process.
final class DotfolderRootWatch: Sendable {
  /// The task that starts the stack watch, calls the action for each change that concerns the
  /// caller, and stops the stack watch at its end.
  private let reader: Task<Void, Never>

  /// Starts to watch `root`.
  ///
  /// - Parameters:
  ///   - root: The folder to watch.
  ///   - source: The source of the layer of `root`, for the stack of one layer.
  ///   - service: The dotfolder watch service of the host.
  ///   - owner: The owner of the watch. ``HostWatchOwners`` keeps it from this call until the
  ///     watch stopped.
  ///   - concerns: Tells whether a change concerns the caller. The default takes each change.
  ///   - onChange: The action for each change that concerns the caller.
  init(
    root: URL, source: DotfolderStack.Source, service: DotfolderWatchService, owner: WatchOwner,
    concerns: @escaping @Sendable (DotfolderChange) -> Bool = { _ in true },
    onChange: @escaping @Sendable () -> Void
  ) {
    let stack = DotfolderStack(layers: [DotfolderStack.Layer(source: source, root: root)])
    // The owner comes before the start: the folder watcher lists the folder during the start.
    let token = HostWatchOwners.add(root, owner: owner)
    reader = Task {
      let watch = await stack.watch(with: service)
      for await change in watch.changes where concerns(change) {
        onChange()
      }
      await watch.stop()
      HostWatchOwners.remove(token)
    }
  }

  /// Cancels the reader task: the stack watch stops at the end of the task.
  deinit {
    reader.cancel()
  }

  /// Tells whether a change of a layer names one file in the root of the layer, or asks to read
  /// the whole layer again.
  ///
  /// - Parameters:
  ///   - change: The change.
  ///   - name: The name of the file in the root of the layer.
  /// - Returns: `true` when the change can concern the file.
  static func names(_ change: DotfolderChange, file name: String) -> Bool {
    change.readsAll || change.relativePaths.contains(name)
  }

  /// Stops each watch of `watches`, one after the other, and returns after each one stopped.
  /// Each store that ends its watches calls it.
  ///
  /// - Parameter watches: The watches.
  static func stopEach(_ watches: some Sequence<DotfolderRootWatch>) async {
    for watch in watches {
      await watch.stop()
    }
  }

  /// Ends the watch and does not wait: the stack watch stops when the reader task ends.
  func cancel() {
    reader.cancel()
  }

  /// Ends the watch, and returns after the stack watch stopped.
  func stop() async {
    reader.cancel()
    await reader.value
  }
}

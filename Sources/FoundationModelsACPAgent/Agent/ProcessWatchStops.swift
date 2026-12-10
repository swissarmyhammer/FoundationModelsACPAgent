/// The stops of the watches of the process at its end, in the one correct order (card ^30w4z4s).
///
/// At the exit of the process, the exit handlers of swift-subprocess and of llama/ggml free their
/// state. A folder event that comes after that time and starts work uses the freed state (a
/// SIGSEGV). Thus the host stops each watch before the exit:
///
/// 1. The code contexts (`CodeContextManager.shutdown()`): after it, no callback of CodeContext
///    starts work (CodeContext f631d98). It is first, because CodeContext watches through the
///    host watcher, and its own stop must see each event that came before.
/// 2. The watch of the profile files of the `models` endpoint (`ProfileStore.stopWatching()`).
/// 3. The watch of the process rule book (`RuleBook.stopWatching()`).
/// 4. The host folder watches (``HostFolderWatcher/stopAll()``), last: after it, no folder event
///    of the process gets to a receiver, also not the events of the watches that the packages
///    keep themselves (Kanban, Rules, Skills, Multitool).
struct ProcessWatchStops: Sendable {
  /// Stops the code context of each working directory.
  let stopCodeContexts: @Sendable () async -> Void

  /// Stops the watch of the profile files.
  let stopProfileWatch: @Sendable () async -> Void

  /// Stops the watch of the rule files of the process.
  let stopRuleWatch: @Sendable () async -> Void

  /// Stops each folder watch of the host.
  let stopHostWatches: @Sendable () async -> Void

  /// Runs the stops, one after the other, in the order of the exit.
  func run() async {
    await stopCodeContexts()
    await stopProfileWatch()
    await stopRuleWatch()
    await stopHostWatches()
  }
}

extension RoutedACPAgent {
  /// The stops of the watches of the process (``ProcessWatchStops``): the code contexts of
  /// ``CodeContextLeases/shared``, the profile watch of ``modelsEndpoint``, the rule book of
  /// ``processRuleGate``, and ``HostFolderWatcher/stopAll()``.
  ///
  /// The rule registry of the agent (``ruleRegistry``) has no public stop of its watch
  /// (FoundationModelsRules c062496): ``HostFolderWatcher/stopAll()`` ends its events.
  nonisolated var processWatchStops: ProcessWatchStops {
    let modelsEndpoint = modelsEndpoint
    let ruleBook = processRuleGate.book
    return ProcessWatchStops(
      stopCodeContexts: { await CodeContextLeases.shared.shutdown() },
      stopProfileWatch: { await modelsEndpoint.stopWatchingProfiles() },
      stopRuleWatch: { await ruleBook.stopWatching() },
      stopHostWatches: { await HostFolderWatcher.stopAll() })
  }

  /// The end of the host process: the end of the agent
  /// (``shutdownAfterConnectionTeardown()``), and then the stop of each watch of the process
  /// (``processWatchStops``).
  ///
  /// Call it one time, as the last step before the exit, when the process has no other agent.
  /// After it, the one folder watcher of the process (``HostFolderWatcher/shared``) gives no
  /// event and refuses each new watch, so no agent of the process can watch a folder again.
  public func shutdownProcess() async {
    await shutdownAfterConnectionTeardown()
    await processWatchStops.run()
  }
}

import Foundation
import Marketplace
import Synchronization

/// One step of the sync of the marketplaces at the launch of the host
/// (``MarketplaceLaunchSync``). A host shows each step as one progress line.
public enum MarketplaceLaunchStep: Sendable, Hashable {
  /// The launch waits for the sync of these git marketplaces. This is the first step of a
  /// launch with a git marketplace.
  case syncing(ids: [String])

  /// One step of the sync of the store: the first clone, the end of the sync of one
  /// marketplace, or an automatic update that is off.
  case sync(ProfileMarketplaceProgress)

  /// A person skipped the wait (``MarketplaceLaunchSync/skip()``). The launch uses the
  /// installed snapshot of these marketplaces, and their sync continues in the background.
  /// This is the last step.
  case skipped(ids: [String])
}

/// The calls of a marketplace store that the launch of the host makes.
/// `LiveMarketplaceStore` and `FolderMarketplaceStore` conform; a test gives a store that
/// fails.
protocol LaunchMarketplaceStore: Sendable {
  /// Does the work on the disk of the launch, with no network.
  ///
  /// - Throws: The load error of the list, or `CancellationError`.
  func prepareSnapshots() async throws

  /// Syncs each marketplace that is on one time, and tells each step. A cancel ends the
  /// wait at once, and the passes that run continue.
  ///
  /// - Parameter progress: Gets each step.
  /// - Throws: The load error of the list, or `CancellationError`.
  func updateAutomatically(
    reporting progress: @escaping @Sendable (ProfileMarketplaceProgress) -> Void) async throws

  /// Ends each fetch of the store.
  func stop() async
}

extension LiveMarketplaceStore: LaunchMarketplaceStore {}

extension FolderMarketplaceStore: LaunchMarketplaceStore {}

/// The sync of the marketplaces at the launch of the host (decision of the user,
/// 2026-12-07: "Wait, show progress, let me skip").
///
/// The host makes one value before its composition, and gives it to
/// `ComposedAgent.compose(...marketplaceLaunch:...)`. The launch then waits for the sync of
/// the marketplaces before it reads the model profiles, and gives each step to the progress
/// of the value. While the launch waits, a person can skip the wait with ``skip()``: the
/// launch goes on at once with the installed snapshots, and the sync continues in the
/// background. ``state`` tells the end of the sync, and `MarketplacesDoctor` shows it.
///
/// There is no time limit: a launch with no skip waits until each server answers or its
/// connection fails.
public final class MarketplaceLaunchSync: Sendable {
  /// The state of a launch sync.
  public enum State: Sendable, Hashable {
    /// The sync did not end yet, or it did not start.
    case waiting

    /// The sync ended, and each marketplace that it read ended with no error.
    case synced

    /// A person skipped the wait. The value is the id of each git marketplace whose sync
    /// did not end at the skip. These marketplaces use their installed snapshot.
    case skipped(ids: [String])

    /// The sync ended, with the text of each error: of the work on the disk, of the sync,
    /// or of one marketplace (`<id>: <error>`). The launch used the snapshots on the disk.
    case failed(errors: [String])
  }

  /// The data that changes during a launch.
  private struct Run: Sendable {
    /// The state of the sync.
    var state = State.waiting

    /// True after ``skip()``.
    var isSkipRequested = false

    /// The task of the wait for the sync, or `nil` when no wait runs.
    var wait: Task<Void, any Error>?

    /// The id of each git marketplace whose sync did not end yet.
    var pending: [String] = []

    /// The text of each error of the launch.
    var errors: [String] = []

    /// The store of the launch, or `nil` before the launch and after ``stop()``.
    var store: (any LaunchMarketplaceStore)?
  }

  /// The data of the launch.
  private let run = Mutex(Run())

  /// Gets each step.
  private let progress: @Sendable (MarketplaceLaunchStep) -> Void

  /// Makes a launch sync.
  ///
  /// - Parameter progress: Gets each step, one at a time. The default shows no step.
  public init(reporting progress: @escaping @Sendable (MarketplaceLaunchStep) -> Void = { _ in }) {
    self.progress = progress
  }

  /// The state of the sync.
  public var state: State {
    run.withLock { $0.state }
  }

  /// Skips the wait for the sync. The launch goes on at once with the installed snapshots,
  /// and its last step is ``MarketplaceLaunchStep/skipped(ids:)``. The sync continues in the
  /// background. A skip before the launch makes the launch skip its wait; a skip after the
  /// end of the wait does nothing.
  public func skip() {
    let wait = run.withLock { run -> Task<Void, any Error>? in
      run.isSkipRequested = true
      return run.wait
    }
    wait?.cancel()
  }

  /// Stops the store of the launch: each fetch of a sync that continues after a skip ends.
  /// The host calls it at its shutdown.
  public func stop() async {
    let store = run.withLock { run -> (any LaunchMarketplaceStore)? in
      defer { run.store = nil }
      return run.store
    }
    await store?.stop()
  }

  /// Runs the launch over a store: the work on the disk, then the wait for the sync. An
  /// error does not stop the launch: the log and ``state`` tell it.
  ///
  /// - Parameters:
  ///   - store: The store of the list of the launch.
  ///   - ids: The id of each git marketplace that the sync reads.
  func run(over store: some LaunchMarketplaceStore, syncing ids: [String]) async {
    run.withLock { run in
      run.store = store
      run.pending = ids
    }
    do {
      try await store.prepareSnapshots()
    } catch {
      record(error, of: "The preparation of the marketplace snapshots")
    }
    if !ids.isEmpty {
      progress(.syncing(ids: ids))
    }
    await waitForTheSync(of: store)
    await end(over: store)
  }

  /// Waits for the sync of the store, until its end or until a skip.
  ///
  /// - Parameter store: The store.
  private func waitForTheSync(of store: some LaunchMarketplaceStore) async {
    // The task starts under the lock, thus a skip either comes before it, and no task
    // starts, or it finds the task and cancels it.
    let started = run.withLock { run -> Task<Void, any Error>? in
      guard !run.isSkipRequested else {
        return nil
      }
      let wait = Task { try await store.updateAutomatically { step in self.record(step) } }
      run.wait = wait
      return wait
    }
    guard let wait = started else {
      return
    }
    do {
      try await withTaskCancellationHandler {
        try await wait.value
      } onCancel: {
        wait.cancel()
      }
    } catch {
      if !run.withLock({ $0.isSkipRequested }) {
        record(error, of: "The sync of the marketplaces")
      }
    }
    run.withLock { $0.wait = nil }
  }

  /// Sets the state at the end of the wait. After a skip, the store stays for the sync that
  /// continues, until ``stop()``. Else each pass ended, thus the store stops.
  ///
  /// - Parameter store: The store.
  private func end(over store: some LaunchMarketplaceStore) async {
    let skipped = run.withLock { run -> [String]? in
      if run.isSkipRequested {
        run.state = .skipped(ids: run.pending)
        return run.pending
      }
      run.state = run.errors.isEmpty ? .synced : .failed(errors: run.errors)
      run.store = nil
      return nil
    }
    guard let skipped else {
      await store.stop()
      return
    }
    ACPAgentTelemetry.logger(.configuration).warning(
      "A person skipped the marketplace sync at launch. The launch uses the installed snapshots.",
      metadata: [ACPAgentTelemetry.LogMetadataKey.eventKind: "\(skipped)"])
    progress(.skipped(ids: skipped))
  }

  /// Records one step of the store, writes it to the log, and gives it to the progress. A
  /// failure is a warning, with its error text and the snapshot that the launch keeps.
  ///
  /// - Parameter step: The step.
  private func record(_ step: ProfileMarketplaceProgress) {
    // A marketplace event carries no URL and no credential, thus the log shows it whole:
    // the id, the error text and the kept version.
    let logger = ACPAgentTelemetry.logger(.configuration)
    if case .finished(let event) = step {
      let id = Self.id(of: event)
      run.withLock { run in
        run.pending.removeAll { $0 == id }
        if case .failed(_, let error, _) = event {
          run.errors.append("\(id): \(error)")
        }
      }
    }
    if case .finished(.failed) = step {
      logger.warning(
        "A marketplace is not current. The launch uses the snapshot that the machine has.",
        metadata: [ACPAgentTelemetry.LogMetadataKey.eventKind: "\(step)"])
    } else {
      logger.info(
        "The sync of the marketplaces at launch made a step.",
        metadata: [ACPAgentTelemetry.LogMetadataKey.eventKind: "\(step)"])
    }
    progress(.sync(step))
  }

  /// Records an error of the launch, and writes it to the log.
  ///
  /// - Parameters:
  ///   - error: The error.
  ///   - work: The work that failed, as the start of the log text.
  private func record(_ error: any Error, of work: String) {
    run.withLock { $0.errors.append(String(describing: error)) }
    ACPAgentTelemetry.logger(.configuration).warning(
      "\(work) failed at launch. The launch reads the profiles that the disk has.",
      metadata: ACPAgentTelemetry.errorMetadata(error))
  }

  /// The id of the marketplace of an event.
  ///
  /// - Parameter event: The event.
  /// - Returns: The id.
  private static func id(of event: MarketplaceEvent) -> String {
    switch event {
    case .updated(let id, _, _), .failed(let id, _, _), .checked(let id, _, _),
      .updateAvailable(let id, _, _):
      return id
    }
  }
}

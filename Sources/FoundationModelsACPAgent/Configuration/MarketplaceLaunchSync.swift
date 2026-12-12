import Foundation
import Logging
import Marketplace
import Synchronization

/// One step of the sync of the marketplaces at the launch of the host
/// (``MarketplaceLaunchSync``). A host shows each step as one progress line.
public enum MarketplaceLaunchStep: Sendable, Hashable {
  /// The launch waits for the sync of these git marketplaces. This is the first step of a
  /// launch with a git marketplace.
  case syncing(ids: [String])

  /// One step of the sync of the store: the first clone, the end of the sync of one
  /// marketplace, an automatic update that is off, or the skip of the wait. After a skip
  /// (``MarketplaceLaunchSync/skip()``) the last step is `skipped(ids:)` of the store: the
  /// launch uses the installed snapshot of these marketplaces, and their sync continues in
  /// the background.
  case sync(ProfileMarketplaceProgress)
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

    /// The sync ended with errors: of the work on the disk, of the sync, or of one marketplace.
    /// The launch used the snapshots on the disk. A person sees each error through
    /// ``MarketplaceSyncPersonText/of(_:)``.
    case failed(errors: [MarketplaceLaunchError])
  }

  /// The data that changes during a launch.
  private struct Run: Sendable {
    /// The state of the sync.
    var state = State.waiting

    /// True after ``skip()``.
    var isSkipRequested = false

    /// The task of the wait for the sync, or `nil` when no wait runs.
    var wait: Task<Void, any Error>?

    /// The ids of the `skipped(ids:)` step of the store, or `nil` before that step.
    var skipped: [String]?

    /// Each error of the launch.
    var errors: [MarketplaceLaunchError] = []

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
  /// and its last step is `skipped(ids:)` of the store. The sync continues in the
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
    run.withLock { $0.store = store }
    do {
      try await store.prepareSnapshots()
    } catch {
      record(error, of: "The preparation of the marketplace snapshots")
    }
    if !ids.isEmpty {
      progress(.syncing(ids: ids))
    }
    await waitForTheSync(of: store)
    await end(over: store, syncing: ids)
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
  /// The store gives the `skipped(ids:)` step of a skip during its wait. A skip before the
  /// wait started gets no step of the store (`ProfileMarketplaceProgress.skipped(ids:)`):
  /// then no sync ended, the skipped ids are each id of the launch, and this call gives the
  /// step, so that the last step of each skip is `skipped(ids:)`.
  ///
  /// - Parameters:
  ///   - store: The store.
  ///   - ids: The id of each git marketplace that the sync reads.
  private func end(over store: some LaunchMarketplaceStore, syncing ids: [String]) async {
    let skip = run.withLock { run -> (ids: [String], fromStore: Bool)? in
      if run.isSkipRequested {
        let skipped = run.skipped ?? ids
        run.state = .skipped(ids: skipped)
        return (skipped, run.skipped != nil)
      }
      run.state = run.errors.isEmpty ? .synced : .failed(errors: run.errors)
      run.store = nil
      return nil
    }
    guard let skip else {
      await store.stop()
      return
    }
    if !skip.fromStore {
      record(.skipped(ids: skip.ids))
    }
  }

  /// Records one step of the store, writes it to the log, and gives it to the progress. A
  /// failure is a warning. A cancel after a skip of a person is no failure: it goes only to the
  /// log, and not to the progress or the errors. The log record holds only the kind of the step,
  /// the id of each marketplace that it names and the code of a cause (``logMetadata(of:)``).
  ///
  /// - Parameter step: The step.
  private func record(_ step: ProfileMarketplaceProgress) {
    let logger = ACPAgentTelemetry.logger(.configuration)
    let metadata = Self.logMetadata(of: step)
    switch step {
    case .finished(.failed(_, _, _, .cancelled)) where run.withLock({ $0.isSkipRequested }):
      // A person skipped the sync, so the cancel is no failure: it gives no line and no error.
      logger.info("A skip of a person cancelled a marketplace sync.", metadata: metadata)
      return
    case .finished(.failed(let id, let error, let keptVersion, let cause)):
      run.withLock {
        $0.errors.append(
          MarketplaceLaunchError(
            marketplaceId: id, cause: cause, keptVersion: keptVersion, text: error))
      }
      logger.warning(
        "A marketplace is not current. The launch uses the snapshot that the machine has.",
        metadata: metadata)
    case .skipped(let ids):
      run.withLock { $0.skipped = ids }
      logger.warning(
        "A person skipped the marketplace sync at launch. The launch uses the installed snapshots.",
        metadata: metadata)
    case .cloning, .finished, .automaticUpdateOff:
      logger.info("The sync of the marketplaces at launch made a step.", metadata: metadata)
    }
    progress(.sync(step))
  }

  /// The log metadata of one step of the store: the kind of the step, the id of each
  /// marketplace that it names, and the code of the typed cause of a failed step.
  ///
  /// The metadata holds no other value of the step. The error text of a failed step comes
  /// from git, and it can hold a remote URL with a credential. The kept version and the
  /// reason of an automatic update that is off are also not in the log.
  ///
  /// - Parameter step: The step.
  /// - Returns: The ``ACPAgentTelemetry/LogMetadataKey/eventKind`` value, for example
  ///   `finished.failed`, the ``ACPAgentTelemetry/LogMetadataKey/marketplaceIds`` value, and for
  ///   a failed step the ``ACPAgentTelemetry/LogMetadataKey/marketplaceSyncCause`` value.
  private static func logMetadata(of step: ProfileMarketplaceProgress) -> Logger.Metadata {
    let ids: [String]
    var kind = ACPAgentTelemetry.caseName(of: step)
    switch step {
    case .cloning(let stepIds), .skipped(let stepIds):
      ids = stepIds
    case .automaticUpdateOff(let id, _, _):
      ids = [id]
    case .finished(let event):
      kind += "." + ACPAgentTelemetry.caseName(of: event)
      ids = [marketplaceId(of: event)]
    }
    var metadata: Logger.Metadata = [
      ACPAgentTelemetry.LogMetadataKey.eventKind: "\(kind)",
      ACPAgentTelemetry.LogMetadataKey.marketplaceIds: .array(ids.map { .string($0) }),
    ]
    if case .finished(.failed(_, _, _, let cause)) = step {
      metadata[ACPAgentTelemetry.LogMetadataKey.marketplaceSyncCause] = "\(cause.rawValue)"
    }
    return metadata
  }

  /// The display id of the marketplace of one event of the store.
  ///
  /// - Parameter event: The event.
  /// - Returns: The id.
  private static func marketplaceId(of event: MarketplaceEvent) -> String {
    switch event {
    case .checked(let id, _, _), .updateAvailable(let id, _, _), .updated(let id, _, _),
      .failed(let id, _, _, _):
      id
    }
  }

  /// Records an error of the launch, and writes it to the log.
  ///
  /// - Parameters:
  ///   - error: The error.
  ///   - work: The work that failed, as the start of the log text.
  private func record(_ error: any Error, of work: String) {
    run.withLock { $0.errors.append(MarketplaceLaunchError(text: String(describing: error))) }
    ACPAgentTelemetry.logger(.configuration).warning(
      "\(work) failed at launch. The launch reads the profiles that the disk has.",
      metadata: ACPAgentTelemetry.errorMetadata(error))
  }
}

/// One error of a launch sync of the marketplaces (``MarketplaceLaunchSync/State/failed(errors:)``).
///
/// The text of the error stays in memory: a git error text can hold a remote URL with a token.
/// A person sees the line of the typed cause instead (``MarketplaceSyncPersonText/of(_:)``).
public struct MarketplaceLaunchError: Sendable, Hashable {
  /// The id of the marketplace whose sync failed, or `nil` for an error of the launch: of the
  /// work on the disk or of the sync as a whole.
  public let marketplaceId: String?

  /// Why the sync of the marketplace failed (Marketplaces ee3c3ab), or `nil` for an error of
  /// the launch.
  public let cause: MarketplaceSyncFailureCause?

  /// The installed version that the marketplace keeps, or `nil` when it keeps none or for an
  /// error of the launch.
  public let keptVersion: String?

  /// The text of the error: of git, of the disk or of the sync.
  public let text: String

  /// Makes the error of one marketplace.
  ///
  /// - Parameters:
  ///   - marketplaceId: The id of the marketplace.
  ///   - cause: Why its sync failed.
  ///   - keptVersion: The installed version that the marketplace keeps, or `nil`.
  ///   - text: The text of the error.
  public init(
    marketplaceId: String, cause: MarketplaceSyncFailureCause, keptVersion: String?, text: String
  ) {
    self.marketplaceId = marketplaceId
    self.cause = cause
    self.keptVersion = keptVersion
    self.text = text
  }

  /// Makes an error of the launch, with no marketplace.
  ///
  /// - Parameter text: The text of the error.
  public init(text: String) {
    marketplaceId = nil
    cause = nil
    keptVersion = nil
    self.text = text
  }
}

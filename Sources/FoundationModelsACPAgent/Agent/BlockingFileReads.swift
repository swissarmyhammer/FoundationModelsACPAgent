import Dispatch
import Synchronization

/// The place where a session runs a synchronous file read that can wait for
/// a long time: off the cooperative thread pool of Swift concurrency (task
/// ^6yt2dpb).
///
/// A coordinated read (`NSFileCoordinator`) waits until each file presenter
/// of the item and each sync engine with a claim on it lets the read go. On a
/// thread of the cooperative pool, that wait holds the thread. The pool has
/// one thread for each core, thus some slow reads stop each other task of the
/// process. A read on the concurrent queue of this type holds a thread of
/// that queue only.
///
/// The session open path reads two times in this manner: the root `AGENT.md`
/// of the working directory (``read(_:)``), and the load of the agent
/// registry (``withReadExecutor(_:afterLateResult:)``), whose build reads
/// each agent file in FoundationModelsAgents.
///
/// **A cancel ends the wait, not the read** (card ^bzk6xe7). A claim that is
/// never let go makes a coordinated read wait for ever, and the thread of
/// the read cannot see the cancel of the task that waits for it. So the task
/// gets a `CancellationError` at once when it is cancelled, and the late
/// result of the read is dropped. The read itself ends only when its claim is
/// let go: the coordinator is in FoundationModelsAgents, and only that
/// package can cancel it.
enum BlockingFileReads {
  /// The label of the queue.
  private static let queueLabel = "FoundationModelsACPAgent.BlockingFileReads"

  /// The concurrent queue of the reads.
  ///
  /// The queue sets no width. A read that waits for a thread waits in the
  /// queue, and the dispatch thread limit of the process
  /// (`kern.wq_max_constrained_threads`) caps the threads. A read that never
  /// ends holds its thread until its claim is let go.
  private static let queue = DispatchQueue(label: queueLabel, attributes: .concurrent)

  /// The task executor over ``queue``, for an async call whose synchronous
  /// part reads.
  private static let executor = BlockingFileReadExecutor(queue: queue)

  /// Runs the synchronous `read` on the queue of the reads, and gives its
  /// value to the task that waits.
  ///
  /// - Parameter read: The read.
  /// - Returns: What `read` gave.
  /// - Throws: `CancellationError` at once when the task is cancelled
  ///   before the read ends. The read then runs to its end, and its value is
  ///   dropped.
  static func read<Value: Sendable>(_ read: @escaping @Sendable () -> Value) async throws -> Value {
    try Task.checkCancellation()
    let answer = FirstResult<Value>()
    return try await withTaskCancellationHandler {
      // The read starts inside the handler: a cancel of a read that started
      // gives the caller its error before `cancel()` returns.
      queue.async { answer.give(.success(read())) }
      return try await answer.value()
    } onCancel: {
      answer.give(.failure(CancellationError()))
    }
  }

  /// Runs the async `operation` with the queue of the reads as its preferred
  /// task executor. The synchronous part of each nonisolated async call of
  /// `operation`, for example the build of `AgentRegistry.load()`, then runs
  /// on that queue. A task that `operation` starts with `Task { }` does not
  /// take the preference.
  ///
  /// The operation runs in a task of its own, so a cancel of the caller
  /// answers the caller at once. The cancel then goes to the task of the
  /// operation. The caller gets its answer first: thus the operation that
  /// the cancel ends cannot answer the caller, and its result is always a
  /// late result.
  ///
  /// - Parameters:
  ///   - operation: The async work that reads.
  ///   - afterLateResult: Runs when `operation` ends after the caller got a
  ///     `CancellationError`: it ends what the dropped result started, for
  ///     example the watch of a loaded registry. It does nothing by default.
  /// - Returns: What `operation` gave.
  /// - Throws: What `operation` throws, or `CancellationError` at once when
  ///   the task is cancelled before `operation` ends.
  static func withReadExecutor<Value: Sendable>(
    _ operation: @escaping @Sendable () async throws -> Value,
    afterLateResult: @escaping @Sendable () async -> Void = {}
  ) async throws -> Value {
    try Task.checkCancellation()
    let answer = FirstResult<Value>()
    let work = Mutex<Task<Void, Never>?>(nil)
    @Sendable func abandon() {
      answer.give(.failure(CancellationError()))
      work.withLock { $0 }?.cancel()
    }
    return try await withTaskCancellationHandler {
      // The work starts inside the handler, as the read of `read(_:)`.
      let started = Task(executorPreference: executor) {
        let result: Result<Value, any Error>
        do {
          result = .success(try await operation())
        } catch {
          result = .failure(error)
        }
        if !answer.give(result) {
          await afterLateResult()
        }
      }
      work.withLock { $0 = started }
      // A cancel that came before the store found no task to cancel.
      if Task.isCancelled {
        abandon()
      }
      return try await answer.value()
    } onCancel: {
      abandon()
    }
  }
}

/// The first of the results that a piece of work and a cancel give, and the
/// one waiter that reads it (card ^bzk6xe7).
///
/// The first ``give(_:)`` wins, and each later one is dropped, so the waiter
/// is resumed exactly one time. The state is under one lock and not in an
/// actor: the cancellation handler of the waiter gives its result
/// synchronously, and it must reach the waiter at once.
final class FirstResult<Value: Sendable>: Sendable {
  /// Where the result and the waiter are.
  private enum State {
    /// No result came, and no waiter waits.
    case empty

    /// A waiter waits, and no result came.
    case waiting(CheckedContinuation<Value, any Error>)

    /// A result came before the waiter.
    case given(Result<Value, any Error>)

    /// The waiter got its result.
    case delivered
  }

  /// The state, under one lock.
  private let state = Mutex(State.empty)

  /// Makes a box with no result.
  init() {}

  /// Gives `result` to the waiter, or keeps it for the waiter, when it is
  /// the first result.
  ///
  /// - Parameter result: The result.
  /// - Returns: `true` when `result` is the first result, `false` when it
  ///   is dropped.
  @discardableResult
  func give(_ result: Result<Value, any Error>) -> Bool {
    let outcome = state.withLock { state -> (isFirst: Bool, waiter: CheckedContinuation<Value, any Error>?) in
      switch state {
      case .empty:
        state = .given(result)
        return (true, nil)
      case .waiting(let waiter):
        state = .delivered
        return (true, waiter)
      case .given, .delivered:
        return (false, nil)
      }
    }
    outcome.waiter?.resume(with: result)
    return outcome.isFirst
  }

  /// The first result, after a wait for it when none came yet. One waiter
  /// only reads the box.
  ///
  /// - Returns: The value of the first result.
  /// - Throws: The error of the first result.
  func value() async throws -> Value {
    try await withCheckedThrowingContinuation { waiter in
      let given = state.withLock { state -> Result<Value, any Error>? in
        switch state {
        case .empty:
          state = .waiting(waiter)
          return nil
        case .given(let result):
          state = .delivered
          return result
        case .waiting, .delivered:
          preconditionFailure("one waiter only reads a FirstResult")
        }
      }
      if let given {
        waiter.resume(with: given)
      }
    }
  }
}

/// A task executor that runs each job on one dispatch queue.
final class BlockingFileReadExecutor: TaskExecutor {
  /// The queue that runs the jobs.
  private let queue: DispatchQueue

  /// Makes an executor over `queue`.
  ///
  /// - Parameter queue: The queue that runs the jobs.
  init(queue: DispatchQueue) {
    self.queue = queue
  }

  /// Runs `job` on the queue, with this executor as the task executor of the
  /// job.
  ///
  /// - Parameter job: The job.
  func enqueue(_ job: consuming ExecutorJob) {
    let unownedJob = UnownedJob(job)
    let executor = asUnownedTaskExecutor()
    queue.async { unownedJob.runSynchronously(on: executor) }
  }
}

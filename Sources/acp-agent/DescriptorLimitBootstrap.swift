import Darwin
import Logging
import System

/// The one place where `acp-agent` bounds the open file descriptors of its
/// process.
///
/// On macOS, `posix_spawn_file_actions_adddup2` and
/// `posix_spawn_file_actions_addclose` refuse a descriptor of `OPEN_MAX`
/// (10240) or more with `EBADF`, also when the soft `RLIMIT_NOFILE` of the
/// process is higher. The kernel gives each new descriptor the lowest free
/// number, thus a process gets such a descriptor only when it holds 10240
/// descriptors or more. Then each spawn of the agent fails:
///
/// - The shell (Multitool `ShellRunner` over swift-subprocess) fails with
///   "Failed to launch the new process. Underlying error: Bad file
///   descriptor", which does not name the cause.
/// - A stdio MCP server (Multitool `StdioServerProcess`) does not fail to
///   spawn. `StdioServerProcess` does not read the results of the two file
///   actions, thus the child starts with the stdin and the stdout of the
///   agent, which in `acp-agent acp` are the ACP wire.
///
/// ``bound()`` lowers a soft limit above ``spawnableDescriptorLimit`` to that
/// limit. Then no descriptor of the agent gets a number that a spawn refuses.
/// A process that is at the limit gets `EMFILE` ("Too many open files") from
/// `pipe()`, and each spawn path reports that cause: swift-subprocess throws
/// "Failed to create pipe", and `StdioServerProcess` throws
/// `pipeCreationFailed`. The bound does not raise a limit, and it keeps the
/// hard limit. Each child inherits the lowered soft limit, and a child can
/// raise its own soft limit again up to the hard limit.
///
/// Only ``AcpAgentCommand/launch(modelChoice:)`` calls ``bound()``. The unit
/// test target links this target, and a test process must not change its own
/// limit: the tests call ``bound(calls:)`` over a stand-in for the two system
/// calls.
enum DescriptorLimitBootstrap {
  /// The highest soft `RLIMIT_NOFILE` at which each descriptor can go to a
  /// child: `OPEN_MAX`.
  static let spawnableDescriptorLimit = rlim_t(OPEN_MAX)

  /// The label of the logger of the bound.
  private static let logLabel = "\(AgentComposition.dotfolderName).descriptor-limit"

  /// The log metadata key of the soft limit before the bound.
  private static let previousSoftLimitMetadataKey = "rlimit.nofile.previous"

  /// The log metadata key of the soft limit after the bound.
  private static let softLimitMetadataKey = "rlimit.nofile.soft"

  /// The log metadata key of the error of a failed system call.
  private static let errorMetadataKey = "error"

  /// The two system calls of the bound, as a seam for the tests.
  struct LimitCalls {
    /// Reads `RLIMIT_NOFILE`, or gives the error of `getrlimit`.
    let read: () -> Result<rlimit, Errno>

    /// Writes `RLIMIT_NOFILE`, and gives the error of `setrlimit`, or `nil`
    /// when the write worked.
    let write: (rlimit) -> Errno?

    /// The calls on this process: `getrlimit` and `setrlimit` of
    /// `RLIMIT_NOFILE`.
    static var process: LimitCalls {
      LimitCalls(
        read: {
          var limit = rlimit()
          return getrlimit(RLIMIT_NOFILE, &limit) == 0
            ? .success(limit) : .failure(Errno(rawValue: errno))
        },
        write: { limit in
          var written = limit
          return setrlimit(RLIMIT_NOFILE, &written) == 0 ? nil : Errno(rawValue: errno)
        })
    }
  }

  /// What one bound did.
  enum Outcome: Equatable {
    /// The soft limit was at or below ``spawnableDescriptorLimit``, and
    /// stays.
    case unchanged(softLimit: rlim_t)

    /// The soft limit went down from `from` to `to`.
    case lowered(from: rlim_t, to: rlim_t)

    /// `getrlimit` failed with the error; the limit stays.
    case readFailed(Errno)

    /// `setrlimit` failed with the error; the limit stays.
    case writeFailed(Errno)

    /// The level of the log record of the outcome: `warning` for a failure,
    /// because the agent then runs with no bound, `info` for a lowered limit,
    /// and `debug` for an unchanged limit.
    var logLevel: Logger.Level {
      switch self {
      case .unchanged: .debug
      case .lowered: .info
      case .readFailed, .writeFailed: .warning
      }
    }

    /// The message of the log record of the outcome.
    var logMessage: Logger.Message {
      switch self {
      case .unchanged: "The open file limit permits each descriptor to go to a child process."
      case .lowered:
        "The agent lowered its open file limit, so that each descriptor can go to a child process."
      case .readFailed:
        "The agent could not read its open file limit. A spawn can fail with a bad file descriptor."
      case .writeFailed:
        "The agent could not lower its open file limit. A spawn can fail with a bad file descriptor."
      }
    }

    /// The metadata of the log record of the outcome: the soft limits, or
    /// the error of the failed call.
    var logMetadata: Logger.Metadata {
      switch self {
      case .unchanged(let softLimit):
        [softLimitMetadataKey: "\(softLimit)"]
      case .lowered(let previous, let softLimit):
        [previousSoftLimitMetadataKey: "\(previous)", softLimitMetadataKey: "\(softLimit)"]
      case .readFailed(let error), .writeFailed(let error):
        [errorMetadataKey: "\(error)"]
      }
    }
  }

  /// Bounds the soft `RLIMIT_NOFILE` of this process, and logs the outcome.
  /// Call it one time, after the logging bootstrap and before the agent
  /// opens a session.
  static func bound() {
    let outcome = bound(calls: .process)
    Logger(label: logLabel).log(
      level: outcome.logLevel, outcome.logMessage, metadata: outcome.logMetadata)
  }

  /// Lowers a soft limit above ``spawnableDescriptorLimit`` to that limit,
  /// through `calls`. The hard limit stays.
  ///
  /// - Parameter calls: The calls that read and write the limit.
  /// - Returns: What the bound did.
  static func bound(calls: LimitCalls) -> Outcome {
    let limit: rlimit
    switch calls.read() {
    case .success(let read): limit = read
    case .failure(let error): return .readFailed(error)
    }
    guard limit.rlim_cur > spawnableDescriptorLimit else {
      return .unchanged(softLimit: limit.rlim_cur)
    }
    let bounded = rlimit(rlim_cur: spawnableDescriptorLimit, rlim_max: limit.rlim_max)
    if let error = calls.write(bounded) {
      return .writeFailed(error)
    }
    return .lowered(from: limit.rlim_cur, to: spawnableDescriptorLimit)
  }
}

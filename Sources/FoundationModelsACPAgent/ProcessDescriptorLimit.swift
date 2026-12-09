import Darwin
import Logging
import System

/// The one place where the agent sets the soft open file limit (`RLIMIT_NOFILE`) of its
/// process. The `acp-agent` CLI and a host app call ``adjustForAgent()`` at their start.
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
/// ``adjust(calls:)`` sets the soft limit to the lower of the hard limit and
/// ``spawnableDescriptorLimit``. Source: `setrlimit(2)`, section COMPATIBILITY,
/// on `RLIMIT_NOFILE`: "Use rlim_cur = min(OPEN_MAX, rlim_max)".
///
/// - A soft limit below goes up. macOS gives a soft limit of 256 to a process
///   that a person starts from Finder or a plain Terminal, and each session,
///   stdio MCP server, shell command and code index of the agent holds
///   descriptors of its own: at 256 a full run gets `EMFILE` early.
/// - A soft limit above ``spawnableDescriptorLimit`` goes down. Then no
///   descriptor of the agent gets a number that a spawn refuses.
///
/// A process that is at the limit gets `EMFILE` ("Too many open files") from
/// `pipe()`, and each spawn path reports that cause: swift-subprocess throws
/// "Failed to create pipe", and `StdioServerProcess` throws
/// `pipeCreationFailed`. The adjust keeps the hard limit. Each child
/// inherits the soft limit, and a child can raise its own soft limit again
/// up to the hard limit.
///
/// A test process must not change its own limit: the tests call
/// ``adjust(calls:)`` over a stand-in for the two system calls.
public enum ProcessDescriptorLimit {
  /// The highest soft `RLIMIT_NOFILE` at which each descriptor can go to a
  /// child: `OPEN_MAX` (`<sys/syslimits.h>`).
  static let spawnableDescriptorLimit = rlim_t(OPEN_MAX)

  /// The log metadata key of the soft limit before the adjust.
  static let previousSoftLimitMetadataKey = "rlimit.nofile.previous"

  /// The log metadata key of the soft limit after the adjust.
  static let softLimitMetadataKey = "rlimit.nofile.soft"

  /// The log metadata key of the soft limit that a failed write asked for.
  static let targetSoftLimitMetadataKey = "rlimit.nofile.target"

  /// The log metadata key of the error of a failed system call.
  static let errorMetadataKey = "error"

  /// The two system calls of the adjust, as a seam for the tests.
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

  /// What one adjust did.
  enum Outcome: Equatable {
    /// The soft limit was at its target, and stays.
    case unchanged(softLimit: rlim_t)

    /// The soft limit went up from `from` to `to`.
    case raised(from: rlim_t, to: rlim_t)

    /// The soft limit went down from `from` to `to`.
    case lowered(from: rlim_t, to: rlim_t)

    /// `getrlimit` failed with the error, before the write (the limit
    /// stays) or after it (the limit that the process has is not known).
    case readFailed(Errno)

    /// `setrlimit` failed with the error; the soft limit `softLimit` stays,
    /// and `target` is the soft limit that the write asked for.
    case writeFailed(Errno, softLimit: rlim_t, target: rlim_t)

    /// The level of the log record of the outcome: `warning` for a failure,
    /// because the agent then runs with a limit that is not its target,
    /// `info` for a changed limit, and `debug` for an unchanged limit.
    var logLevel: Logger.Level {
      switch self {
      case .unchanged: .debug
      case .raised, .lowered: .info
      case .readFailed, .writeFailed: .warning
      }
    }

    /// The message of the log record of the outcome.
    var logMessage: Logger.Message {
      switch self {
      case .unchanged: "The open file limit permits each descriptor to go to a child process."
      case .raised:
        "The agent raised its open file limit."
      case .lowered:
        "The agent lowered its open file limit, so that each descriptor can go to a child process."
      case .readFailed:
        "The agent could not read its open file limit. An open or a spawn can fail."
      case .writeFailed:
        "The agent could not change its open file limit. An open or a spawn can fail."
      }
    }

    /// The metadata of the log record of the outcome: the soft limit
    /// before and after the adjust, and for a failure the error, and the
    /// soft limit that a failed write asked for.
    var logMetadata: Logger.Metadata {
      switch self {
      case .unchanged(let softLimit):
        limitMetadata(previous: softLimit, softLimit: softLimit)
      case .raised(let previous, let softLimit), .lowered(let previous, let softLimit):
        limitMetadata(previous: previous, softLimit: softLimit)
      case .readFailed(let error):
        [errorMetadataKey: "\(error)"]
      case .writeFailed(let error, let softLimit, let target):
        limitMetadata(previous: softLimit, softLimit: softLimit).merging(
          [targetSoftLimitMetadataKey: "\(target)", errorMetadataKey: "\(error)"]
        ) { _, added in added }
      }
    }

    /// The metadata of the soft limit before and after the adjust.
    ///
    /// - Parameters:
    ///   - previous: The soft limit before the adjust.
    ///   - softLimit: The soft limit after the adjust.
    /// - Returns: The metadata.
    private func limitMetadata(previous: rlim_t, softLimit: rlim_t) -> Logger.Metadata {
      [previousSoftLimitMetadataKey: "\(previous)", softLimitMetadataKey: "\(softLimit)"]
    }
  }

  /// Sets the soft `RLIMIT_NOFILE` of this process by the rule of
  /// ``adjust(calls:)``, and logs the outcome. The call raises a lower soft limit and lowers a
  /// higher one. A failed call is logged, and the process goes on with its limit as it was.
  ///
  /// Call it one time at the start of the process, before the agent opens a session or spawns
  /// a child. A host app calls it before it makes its first agent; the `acp-agent` CLI calls it
  /// after its logging bootstrap, so the record goes to the backend of that bootstrap.
  public static func adjustForAgent() {
    let outcome = adjust(calls: .process)
    ACPAgentTelemetry.logger(.descriptorLimit).log(
      level: outcome.logLevel, outcome.logMessage, metadata: outcome.logMetadata)
  }

  /// Sets the soft limit to ``targetSoftLimit(hardLimit:)`` through
  /// `calls`: a lower soft limit goes up, and a higher one goes down. The
  /// hard limit stays. After the write, a second read gives the soft limit
  /// that the process has, because the kernel can give less than the write
  /// asked for. The outcome compares that limit with the limit before.
  ///
  /// - Parameter calls: The calls that read and write the limit.
  /// - Returns: What the adjust did.
  static func adjust(calls: LimitCalls) -> Outcome {
    let limit: rlimit
    switch calls.read() {
    case .success(let read): limit = read
    case .failure(let error): return .readFailed(error)
    }
    let target = targetSoftLimit(hardLimit: limit.rlim_max)
    guard limit.rlim_cur != target else {
      return .unchanged(softLimit: limit.rlim_cur)
    }
    if let error = calls.write(rlimit(rlim_cur: target, rlim_max: limit.rlim_max)) {
      return .writeFailed(error, softLimit: limit.rlim_cur, target: target)
    }
    switch calls.read() {
    case .success(let after): return change(from: limit.rlim_cur, to: after.rlim_cur)
    case .failure(let error): return .readFailed(error)
    }
  }

  /// The outcome of a change of the soft limit from `previous` to `after`.
  ///
  /// - Parameters:
  ///   - previous: The soft limit before the write.
  ///   - after: The soft limit that the process has after the write.
  /// - Returns: Raised, lowered, or unchanged.
  private static func change(from previous: rlim_t, to after: rlim_t) -> Outcome {
    if after > previous { return .raised(from: previous, to: after) }
    if after < previous { return .lowered(from: previous, to: after) }
    return .unchanged(softLimit: after)
  }

  /// The soft limit of the agent: the lower of `hardLimit` and
  /// ``spawnableDescriptorLimit``. A soft limit cannot be above the hard
  /// limit, and a descriptor at ``spawnableDescriptorLimit`` or above cannot
  /// go to a child.
  ///
  /// - Parameter hardLimit: The hard `RLIMIT_NOFILE` of the process.
  /// - Returns: The soft limit.
  static func targetSoftLimit(hardLimit: rlim_t) -> rlim_t {
    min(hardLimit, spawnableDescriptorLimit)
  }
}

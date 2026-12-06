import Darwin
import Logging
import System
import Testing

@testable import acp_agent

/// The bound on the open file descriptors of the `acp-agent` process
/// (``DescriptorLimitBootstrap``).
///
/// On macOS, `posix_spawn_file_actions_adddup2` refuses a descriptor of
/// `OPEN_MAX` (10240) or more with `EBADF`, also when the soft limit of the
/// process is higher. The bound lowers a higher soft limit to `OPEN_MAX`, so
/// that each descriptor of the agent can go to a child.
///
/// A test process must not change its own limit. Thus each case gives the
/// bound a recorder in place of `getrlimit` and `setrlimit`
/// (``DescriptorLimitBootstrap/LimitCalls``), and needs no real descriptor.
struct DescriptorLimitBootstrapTests {
  // MARK: - Constants

  /// A soft limit above `OPEN_MAX`: the soft limit of a shell with
  /// `ulimit -n 1048576`.
  private static let highSoftLimit: rlim_t = 1_048_576

  /// A soft limit below `OPEN_MAX`: the default soft limit of a macOS shell.
  private static let lowSoftLimit: rlim_t = 256

  /// The hard limit of each case: above both soft limits.
  private static let hardLimit: rlim_t = 2_097_152

  /// The error of a failed call.
  private static let failure = Errno.notPermitted

  // MARK: - The bound

  /// A soft limit above `OPEN_MAX` goes down to `OPEN_MAX`.
  @Test func aSoftLimitAboveTheSpawnLimitGoesDownToTheSpawnLimit() {
    let recorder = LimitCallRecorder(softLimit: Self.highSoftLimit, hardLimit: Self.hardLimit)

    let outcome = DescriptorLimitBootstrap.bound(calls: recorder.calls)

    #expect(
      outcome
        == .lowered(
          from: Self.highSoftLimit, to: DescriptorLimitBootstrap.spawnableDescriptorLimit))
  }

  /// The bound writes the hard limit back unchanged: it lowers only the
  /// soft limit, so a child can raise its own soft limit again.
  @Test func theBoundKeepsTheHardLimit() {
    let recorder = LimitCallRecorder(softLimit: Self.highSoftLimit, hardLimit: Self.hardLimit)

    _ = DescriptorLimitBootstrap.bound(calls: recorder.calls)

    #expect(recorder.writtenLimits.map(\.rlim_max) == [Self.hardLimit])
  }

  /// A soft limit at or below `OPEN_MAX` stays, and the bound writes
  /// nothing.
  @Test func aSoftLimitBelowTheSpawnLimitStays() {
    let recorder = LimitCallRecorder(softLimit: Self.lowSoftLimit, hardLimit: Self.hardLimit)

    let outcome = DescriptorLimitBootstrap.bound(calls: recorder.calls)

    #expect(outcome == .unchanged(softLimit: Self.lowSoftLimit) && recorder.writtenLimits.isEmpty)
  }

  /// A read that fails gives its error, and the bound writes nothing.
  @Test func aReadFailureGivesTheReadError() {
    let recorder = LimitCallRecorder(
      softLimit: Self.highSoftLimit, hardLimit: Self.hardLimit, readFailure: Self.failure)

    let outcome = DescriptorLimitBootstrap.bound(calls: recorder.calls)

    #expect(outcome == .readFailed(Self.failure) && recorder.writtenLimits.isEmpty)
  }

  /// A write that fails gives its error.
  @Test func aWriteFailureGivesTheWriteError() {
    let recorder = LimitCallRecorder(
      softLimit: Self.highSoftLimit, hardLimit: Self.hardLimit, writeFailure: Self.failure)

    let outcome = DescriptorLimitBootstrap.bound(calls: recorder.calls)

    #expect(outcome == .writeFailed(Self.failure))
  }

  // MARK: - The log record

  /// A failed bound logs at `warning`, the level that reaches stderr: the
  /// agent then runs with no guard, and a person must see why.
  @Test(arguments: [
    DescriptorLimitBootstrap.Outcome.readFailed(.notPermitted),
    DescriptorLimitBootstrap.Outcome.writeFailed(.notPermitted),
  ])
  func aFailedBoundLogsAWarning(outcome: DescriptorLimitBootstrap.Outcome) {
    #expect(outcome.logLevel == .warning)
  }

  /// A bound that worked logs below the stderr level of the CLI
  /// (``TelemetryBootstrap/standardErrorLogLevel``): it is no failure.
  @Test(arguments: [
    DescriptorLimitBootstrap.Outcome.unchanged(softLimit: 256),
    DescriptorLimitBootstrap.Outcome.lowered(from: 1_048_576, to: 10_240),
  ])
  func aBoundThatWorkedLogsBelowTheStandardErrorLevel(outcome: DescriptorLimitBootstrap.Outcome) {
    #expect(outcome.logLevel < TelemetryBootstrap.standardErrorLogLevel)
  }
}

/// A stand-in for `getrlimit` and `setrlimit`: it reads a fixed limit, keeps
/// each limit the bound writes, and fails a call with a given error.
private final class LimitCallRecorder {
  /// The limit that a read gives.
  private let limit: rlimit

  /// The error of each read, or `nil` for a read that works.
  private let readFailure: Errno?

  /// The error of each write, or `nil` for a write that works.
  private let writeFailure: Errno?

  /// Each limit that the bound wrote, in order.
  private(set) var writtenLimits: [rlimit] = []

  /// Makes a recorder.
  ///
  /// - Parameters:
  ///   - softLimit: The soft limit that a read gives.
  ///   - hardLimit: The hard limit that a read gives.
  ///   - readFailure: The error of each read, or `nil`.
  ///   - writeFailure: The error of each write, or `nil`.
  init(
    softLimit: rlim_t, hardLimit: rlim_t, readFailure: Errno? = nil, writeFailure: Errno? = nil
  ) {
    self.limit = rlimit(rlim_cur: softLimit, rlim_max: hardLimit)
    self.readFailure = readFailure
    self.writeFailure = writeFailure
  }

  /// The two calls of the bound, over this recorder.
  var calls: DescriptorLimitBootstrap.LimitCalls {
    DescriptorLimitBootstrap.LimitCalls(
      read: { [self] in readFailure.map { .failure($0) } ?? .success(limit) },
      write: { [self] written in
        writtenLimits.append(written)
        return writeFailure
      })
  }
}

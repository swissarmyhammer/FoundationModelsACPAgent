import Darwin
import Logging
import System
import Testing

@testable import FoundationModelsACPAgent
@testable import acp_agent

/// The open file limit of the agent process (``ProcessDescriptorLimit``).
///
/// At the start of the process the soft `RLIMIT_NOFILE` goes to the lower of
/// the hard limit and `OPEN_MAX` (10240). A soft limit of 256, the limit that
/// macOS gives a process that a person starts from Finder or a plain
/// Terminal, goes up. A soft limit above `OPEN_MAX` goes down, because
/// `posix_spawn_file_actions_adddup2` refuses a descriptor of `OPEN_MAX` or
/// more with `EBADF`, also when the soft limit of the process is higher.
///
/// A test process must not change its own limit. Thus each case gives the
/// adjust a recorder in place of `getrlimit` and `setrlimit`
/// (``ProcessDescriptorLimit/LimitCalls``), and needs no real descriptor.
struct ProcessDescriptorLimitTests {
  // MARK: - Constants

  /// A soft limit above `OPEN_MAX`: the soft limit of a shell with
  /// `ulimit -n 1048576`.
  private static let highSoftLimit: rlim_t = 1_048_576

  /// The default soft limit of a macOS process that a person starts from
  /// Finder or a plain Terminal.
  private static let defaultSoftLimit: rlim_t = 256

  /// The hard limit of each case but one: above each soft limit and above
  /// `OPEN_MAX`.
  private static let hardLimit: rlim_t = 2_097_152

  /// A hard limit below `OPEN_MAX` and above ``defaultSoftLimit``.
  private static let lowHardLimit: rlim_t = 1_024

  /// The error of a failed call.
  private static let failure = Errno.notPermitted

  /// The soft limit that each start gives when the hard limit is above
  /// `OPEN_MAX`.
  private static let spawnableLimit = ProcessDescriptorLimit.spawnableDescriptorLimit

  // MARK: - The adjust

  /// The default soft limit of 256 goes up to `OPEN_MAX`.
  @Test func theDefaultSoftLimitGoesUpToTheSpawnLimit() {
    let recorder = LimitCallRecorder(softLimit: Self.defaultSoftLimit, hardLimit: Self.hardLimit)

    _ = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(recorder.writtenLimits.map(\.rlim_cur) == [Self.spawnableLimit])
  }

  /// A soft limit at `OPEN_MAX` stays, and the adjust writes nothing.
  @Test func aSoftLimitAtTheSpawnLimitStays() {
    let recorder = LimitCallRecorder(softLimit: Self.spawnableLimit, hardLimit: Self.hardLimit)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome == .unchanged(softLimit: Self.spawnableLimit) && recorder.writtenLimits.isEmpty)
  }

  /// A soft limit above `OPEN_MAX` goes down to `OPEN_MAX`.
  @Test func aSoftLimitAboveTheSpawnLimitGoesDownToTheSpawnLimit() {
    let recorder = LimitCallRecorder(softLimit: Self.highSoftLimit, hardLimit: Self.hardLimit)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome == .lowered(from: Self.highSoftLimit, to: Self.spawnableLimit))
  }

  /// A hard limit below `OPEN_MAX` is the highest soft limit: the soft
  /// limit goes up to the hard limit, the lower of the two.
  @Test func aHardLimitBelowTheSpawnLimitGivesTheHardLimit() {
    let recorder = LimitCallRecorder(softLimit: Self.defaultSoftLimit, hardLimit: Self.lowHardLimit)

    _ = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(recorder.writtenLimits.map(\.rlim_cur) == [Self.lowHardLimit])
  }

  /// The adjust writes the hard limit back unchanged: it changes only the
  /// soft limit, so a child can raise its own soft limit again.
  @Test func theAdjustKeepsTheHardLimit() {
    let recorder = LimitCallRecorder(softLimit: Self.highSoftLimit, hardLimit: Self.hardLimit)

    _ = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(recorder.writtenLimits.map(\.rlim_max) == [Self.hardLimit])
  }

  /// A read that fails gives its error, and the adjust writes nothing.
  @Test func aReadFailureGivesTheReadError() {
    let recorder = LimitCallRecorder(
      softLimit: Self.highSoftLimit, hardLimit: Self.hardLimit, readFailure: Self.failure)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome == .readFailed(Self.failure) && recorder.writtenLimits.isEmpty)
  }

  /// A write that fails gives its error in the log record.
  @Test func aWriteFailureLogsTheWriteError() {
    let recorder = LimitCallRecorder(
      softLimit: Self.highSoftLimit, hardLimit: Self.hardLimit, writeFailure: Self.failure)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome.logMetadata[ProcessDescriptorLimit.errorMetadataKey] == "\(Self.failure)")
  }

  // MARK: - The log record

  /// A raise that `setrlimit` refuses logs a warning, the level that reaches
  /// the stderr of the CLI, and the adjust returns: the failure is not
  /// fatal, and the process goes on with its limit.
  @Test func aFailedRaiseLogsAWarning() {
    let recorder = LimitCallRecorder(
      softLimit: Self.defaultSoftLimit, hardLimit: Self.hardLimit, writeFailure: Self.failure)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome.logLevel == .warning)
  }

  /// The warning of a failed raise names the soft limit that stays.
  @Test func aFailedRaiseLogsTheSoftLimitThatStays() {
    let recorder = LimitCallRecorder(
      softLimit: Self.defaultSoftLimit, hardLimit: Self.hardLimit, writeFailure: Self.failure)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(
      outcome.logMetadata[ProcessDescriptorLimit.previousSoftLimitMetadataKey]
        == "\(Self.defaultSoftLimit)")
  }

  /// The record of a raise names the soft limit before and after it.
  @Test func aRaiseLogsTheSoftLimitBeforeAndAfter() {
    let recorder = LimitCallRecorder(softLimit: Self.defaultSoftLimit, hardLimit: Self.hardLimit)

    let metadata = ProcessDescriptorLimit.adjust(calls: recorder.calls).logMetadata

    #expect(
      metadata[ProcessDescriptorLimit.previousSoftLimitMetadataKey] == "\(Self.defaultSoftLimit)"
        && metadata[ProcessDescriptorLimit.softLimitMetadataKey] == "\(Self.spawnableLimit)")
  }

  /// A failed read logs a warning: the agent then runs with a limit it
  /// does not know, and a person must see why.
  @Test func aFailedReadLogsAWarning() {
    let recorder = LimitCallRecorder(
      softLimit: Self.defaultSoftLimit, hardLimit: Self.hardLimit, readFailure: Self.failure)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome.logLevel == .warning)
  }

  /// An adjust that worked logs below the stderr level of the CLI
  /// (``TelemetryBootstrap/standardErrorLogLevel``): it is no failure.
  @Test(arguments: [defaultSoftLimit, spawnableLimit, highSoftLimit])
  func anAdjustThatWorkedLogsBelowTheStandardErrorLevel(softLimit: rlim_t) {
    let recorder = LimitCallRecorder(softLimit: softLimit, hardLimit: Self.hardLimit)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome.logLevel < TelemetryBootstrap.standardErrorLogLevel)
  }
}

/// A stand-in for `getrlimit` and `setrlimit`: it reads a fixed limit, keeps
/// each limit the adjust writes, and fails a call with a given error.
private final class LimitCallRecorder {
  /// The limit that a read gives.
  private let limit: rlimit

  /// The error of each read, or `nil` for a read that works.
  private let readFailure: Errno?

  /// The error of each write, or `nil` for a write that works.
  private let writeFailure: Errno?

  /// Each limit that the adjust wrote, in order.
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

  /// The two calls of the adjust, over this recorder.
  var calls: ProcessDescriptorLimit.LimitCalls {
    ProcessDescriptorLimit.LimitCalls(
      read: { [self] in readFailure.map { .failure($0) } ?? .success(limit) },
      write: { [self] written in
        writtenLimits.append(written)
        return writeFailure
      })
  }
}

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

  /// No hard limit: `RLIM_INFINITY` of `<sys/resource.h>`,
  /// `(((__uint64_t)1 << 63) - 1)`. Swift does not import that macro.
  private static let infiniteHardLimit: rlim_t = (1 << 63) - 1

  /// A soft limit that the kernel gives in place of a higher written soft
  /// limit: below `OPEN_MAX` and above ``defaultSoftLimit``.
  private static let kernelCap: rlim_t = 4_096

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

  /// The raise of the default soft limit gives the raised outcome, from 256
  /// to `OPEN_MAX`.
  @Test func theRaiseOfTheDefaultSoftLimitGivesTheRaisedOutcome() {
    let recorder = LimitCallRecorder(softLimit: Self.defaultSoftLimit, hardLimit: Self.hardLimit)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome == .raised(from: Self.defaultSoftLimit, to: Self.spawnableLimit))
  }

  /// With no hard limit (`RLIM_INFINITY`), the default soft limit goes up to
  /// `OPEN_MAX`.
  @Test func anInfiniteHardLimitRaisesTheDefaultSoftLimitToTheSpawnLimit() {
    let recorder = LimitCallRecorder(
      softLimit: Self.defaultSoftLimit, hardLimit: Self.infiniteHardLimit)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome == .raised(from: Self.defaultSoftLimit, to: Self.spawnableLimit))
  }

  /// With no hard limit (`RLIM_INFINITY`), a soft limit above `OPEN_MAX` goes
  /// down to `OPEN_MAX`.
  @Test func anInfiniteHardLimitLowersASoftLimitAboveTheSpawnLimit() {
    let recorder = LimitCallRecorder(
      softLimit: Self.highSoftLimit, hardLimit: Self.infiniteHardLimit)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome == .lowered(from: Self.highSoftLimit, to: Self.spawnableLimit))
  }

  /// A soft limit at a hard limit below `OPEN_MAX` is at its target: it
  /// stays, and the adjust writes nothing.
  @Test func aSoftLimitAtAHardLimitBelowTheSpawnLimitStays() {
    let recorder = LimitCallRecorder(softLimit: Self.lowHardLimit, hardLimit: Self.lowHardLimit)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome == .unchanged(softLimit: Self.lowHardLimit) && recorder.writtenLimits.isEmpty)
  }

  /// The soft limit after the adjust is the limit that the process has: a
  /// read after the write gives it. The kernel can give less than the write
  /// asked for.
  @Test func theLimitAfterTheAdjustIsTheLimitThatTheProcessHas() {
    let recorder = LimitCallRecorder(
      softLimit: Self.defaultSoftLimit, hardLimit: Self.hardLimit, kernelCap: Self.kernelCap)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome == .raised(from: Self.defaultSoftLimit, to: Self.kernelCap))
  }

  /// A write that the kernel keeps at the soft limit of before changes
  /// nothing: the outcome is unchanged.
  @Test func aWriteThatTheKernelKeepsAtTheOldLimitGivesTheUnchangedOutcome() {
    let recorder = LimitCallRecorder(
      softLimit: Self.defaultSoftLimit, hardLimit: Self.hardLimit,
      kernelCap: Self.defaultSoftLimit)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome == .unchanged(softLimit: Self.defaultSoftLimit))
  }

  /// A read after the write that fails gives its error.
  @Test func aReadFailureAfterTheWriteGivesTheReadError() {
    let recorder = LimitCallRecorder(
      softLimit: Self.defaultSoftLimit, hardLimit: Self.hardLimit, rereadFailure: Self.failure)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(outcome == .readFailed(Self.failure))
  }

  /// A write that fails gives the write-failed outcome, with the soft limit
  /// that stays and the soft limit that the write asked for.
  @Test func aWriteFailureGivesTheWriteFailedOutcome() {
    let recorder = LimitCallRecorder(
      softLimit: Self.defaultSoftLimit, hardLimit: Self.hardLimit, writeFailure: Self.failure)

    let outcome = ProcessDescriptorLimit.adjust(calls: recorder.calls)

    #expect(
      outcome
        == .writeFailed(Self.failure, softLimit: Self.defaultSoftLimit, target: Self.spawnableLimit)
    )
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

/// A stand-in for `getrlimit` and `setrlimit`: the first read gives a fixed
/// limit, a write that works changes the limit that the next read gives, and
/// a call fails with a given error. It keeps each limit that the adjust
/// writes.
private final class LimitCallRecorder {
  /// The limit that the next read gives.
  private var limit: rlimit

  /// The error of the first read, or `nil` for a read that works.
  private let readFailure: Errno?

  /// The error of each read after the first, or `nil` for a read that works.
  private let rereadFailure: Errno?

  /// The error of each write, or `nil` for a write that works.
  private let writeFailure: Errno?

  /// The highest soft limit that a write gives the process, as a kernel
  /// that caps the limit, or `nil` for a write that gives what it asks for.
  private let kernelCap: rlim_t?

  /// The count of reads so far.
  private var readCount = 0

  /// Each limit that the adjust wrote, in order.
  private(set) var writtenLimits: [rlimit] = []

  /// Makes a recorder.
  ///
  /// - Parameters:
  ///   - softLimit: The soft limit that the first read gives.
  ///   - hardLimit: The hard limit that the first read gives.
  ///   - readFailure: The error of the first read, or `nil`.
  ///   - rereadFailure: The error of each read after the first, or `nil`.
  ///   - writeFailure: The error of each write, or `nil`.
  ///   - kernelCap: The highest soft limit that a write gives, or `nil`.
  init(
    softLimit: rlim_t, hardLimit: rlim_t, readFailure: Errno? = nil,
    rereadFailure: Errno? = nil, writeFailure: Errno? = nil, kernelCap: rlim_t? = nil
  ) {
    self.limit = rlimit(rlim_cur: softLimit, rlim_max: hardLimit)
    self.readFailure = readFailure
    self.rereadFailure = rereadFailure
    self.writeFailure = writeFailure
    self.kernelCap = kernelCap
  }

  /// The two calls of the adjust, over this recorder.
  var calls: ProcessDescriptorLimit.LimitCalls {
    ProcessDescriptorLimit.LimitCalls(
      read: { [self] in read() },
      write: { [self] written in write(written) })
  }

  /// Gives the limit, or the error of this read.
  ///
  /// - Returns: The limit, or the error.
  private func read() -> Result<rlimit, Errno> {
    readCount += 1
    let failure = readCount == 1 ? readFailure : rereadFailure
    return failure.map { .failure($0) } ?? .success(limit)
  }

  /// Records `written`, and changes the limit when the write works.
  ///
  /// - Parameter written: The limit that the adjust writes.
  /// - Returns: The error of the write, or `nil`.
  private func write(_ written: rlimit) -> Errno? {
    writtenLimits.append(written)
    if let writeFailure { return writeFailure }
    let soft = kernelCap.map { min($0, written.rlim_cur) } ?? written.rlim_cur
    limit = rlimit(rlim_cur: soft, rlim_max: written.rlim_max)
    return nil
  }
}

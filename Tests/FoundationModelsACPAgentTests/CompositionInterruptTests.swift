import ArgumentParser
import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Synchronization
import Testing

@testable import FoundationModelsACPAgent
@testable import acp_agent

/// A ``ModelLoader`` that writes the part file a transfer leaves behind and
/// then stops in the download until its task is cancelled.
///
/// It stands for a real download of a many-gigabyte model: the transfer has
/// started, some bytes are on disk, and the only thing that ends it is the
/// person who presses `Ctrl-C`. ``waitForCancellation()`` is what makes the
/// stop end only at the cancel, so the suite needs no network, no weights
/// and no clock.
private struct ParkingDownloadLoader: ModelLoader {
  /// The directory standing in for the Hugging Face cache.
  let cacheDirectory: URL

  /// Yielded once the transfer has written its part file and stopped.
  let parked: AsyncStream<Void>.Continuation

  /// The bytes a part file holds — the share of the transfer that already
  /// reached the disk.
  static let partFileByteCount = 512

  /// The bytes the whole transfer would have moved, had it finished.
  static let totalByteCount = 4096

  /// The name of the part file the interrupted transfer leaves behind.
  static let partFileName = "weights.safetensors.incomplete"

  /// Everything but the stopped transfer is the shared stub loader's work,
  /// so the containers this loader vends are the ones every other suite
  /// runs on.
  private let stub = StubModelLoader()

  /// The part file one interrupted transfer leaves behind.
  ///
  /// - Parameter directory: The cache directory the transfer writes into.
  /// - Returns: The part file's location.
  static func partFileURL(in directory: URL) -> URL {
    directory.appendingPathComponent(partFileName)
  }

  func loadLLM(
    ref: ModelRef,
    slot: ModelSlot,
    context: Int,
    kvCache: KVCacheQuantization?,
    reporting: @escaping @Sendable (DownloadProgress) -> Void
  ) async throws -> any LoadedLLMContainer {
    // The bytes that reach the disk before the transfer stops. Nothing
    // below removes them, which is the claim the suite reads back.
    try Data(repeating: 0, count: Self.partFileByteCount)
      .write(to: Self.partFileURL(in: cacheDirectory))
    reporting(
      DownloadProgress(
        bytesDownloaded: Int64(Self.partFileByteCount),
        bytesTotal: Int64(Self.totalByteCount)))
    parked.yield()
    // The transfer stops until a cancel: only the cancel ends it.
    try await waitForCancellation()
    return try await stub.loadLLM(
      ref: ref, slot: slot, context: context, kvCache: kvCache, reporting: reporting)
  }

  func loadEmbedder(
    ref: ModelRef,
    slot: ModelSlot,
    reporting: @escaping @Sendable (DownloadProgress) -> Void
  ) async throws -> any LoadedEmbeddingContainer {
    try await stub.loadEmbedder(ref: ref, slot: slot, reporting: reporting)
  }

  func preload(container: any LoadedModelContainer) async throws {
    try await stub.preload(container: container)
  }
}

/// The interrupt of the composition window (cli-plan.md §5.9): a `Ctrl-C`
/// during a model download stops the resolution, the run exits 4, and the
/// partly downloaded model stays in the Hugging Face cache.
///
/// **No case here arms a real signal**, for the reason ``InterruptTests``
/// gives: `signal(SIGINT, SIG_IGN)` changes the disposition of the whole
/// process, and this process is the test runner. Each case drives the
/// production reaction through a scripted watch instead.
///
/// The download is a real `Router.resolve(profile:reporting:)` over a loader
/// that stops in the transfer, so what these cases cancel is the resolve
/// itself and not a stand-in for it.
@Suite(.stubModel, .closesHarnesses) struct CompositionInterruptTests {
  /// The prompt of every run here. It is never answered: each case ends in
  /// the composition, before a prompt begins.
  private static let promptText = "write a haiku"

  /// The exit code a shell gives to a process that `SIGTERM` ended: 128
  /// and the signal number 15.
  private static let signalEndExitCode: Int32 = 143

  /// Records whether the composition task was cancelled when the
  /// composition failed.
  private final class CancelRecord: Sendable {
    /// `true` once a failed composition saw its task cancelled.
    private let cancelled = Mutex(false)

    /// Records the cancel state of the task of a failed composition.
    ///
    /// - Parameter isCancelled: Whether the task was cancelled.
    func record(_ isCancelled: Bool) {
      cancelled.withLock { $0 = isCancelled }
    }

    /// `true` once a failed composition saw its task cancelled.
    var wasCancelled: Bool {
      cancelled.withLock { $0 }
    }
  }

  /// A composer that resolves a real profile through a loader stopped in
  /// the download, and the cache directory that loader writes into.
  ///
  /// - Parameter label: The directory label, so a leftover directory says
  ///   where it came from.
  /// - Returns: The cache directory, the stream that reports the stop, and
  ///   the composer to run under a watch.
  private static func makeParkedComposer(label: String) -> (
    cacheDirectory: URL,
    parked: AsyncStream<Void>,
    compose: @Sendable () async throws -> AgentComposition.Composed
  ) {
    let cacheDirectory = makeResolvedDirectory(label: "\(label)-hub-cache")
    let (parked, continuation) = AsyncStream<Void>.makeStream()
    let loader = ParkingDownloadLoader(
      cacheDirectory: cacheDirectory, parked: continuation)
    return (
      cacheDirectory,
      parked,
      { try await CLICompositionFixture.make(loader: loader, label: label) }
    )
  }

  /// Returns once the transfer has written its part file and stopped.
  ///
  /// - Parameter parked: The stream the loader reports the stop on.
  /// - Throws: `CancellationError` when the task of the wait is cancelled
  ///   first, and ``WaitEndedOnFailure`` when the stream ends with no stop.
  private static func awaitParkedDownload(_ parked: AsyncStream<Void>) async throws {
    if await TestWait.first(of: parked, "the download stops in the transfer") != nil {
      return
    }
    // The end of the stream before the stop is a failure. A cancel of the task is not that failure.
    try Task.checkCancellation()
    throw WaitEndedOnFailure(
      condition: "the download stops in the transfer", event: "the stream ended")
  }

  // MARK: - The download (cli-plan.md §5.9)

  /// The first interrupt during the download stops the run, and the run
  /// reports the `cancelled` stop reason that exit 4 belongs to.
  @Test
  func aFirstInterruptDuringTheDownloadEndsTheRunCancelled() async throws {
    let fixture = ConfigCommandFixture(label: "CompositionInterruptTests-download")
    let capture = try AnswerCapture(label: "CompositionInterruptTests-download-answer")
    let parked = Self.makeParkedComposer(label: "CompositionInterruptTests-download")
    let run = try #require(
      try AcpAgentCommand.parseAsRoot(
        ["run", "--cwd", fixture.workspace.path, Self.promptText])
        as? AcpAgentCommand.Run)

    // The watch is armed only once the transfer has stopped, so the
    // signal lands squarely inside the download.
    let result = try await run.perform(
      environment: fixture.makeStubEnvironment(),
      into: capture.writer,
      interruptedBy: Self.armed(after: parked.parked),
      composedBy: parked.compose)

    #expect(result.stopReason == .cancelled)
    #expect(AgentExitCode(prompt: result) == .cancelled)
  }

  /// The download the interrupt stopped leaves its part file in the cache,
  /// so the next run continues it instead of starting it again.
  @Test
  func aCancelledDownloadKeepsThePartFileInTheCache() async throws {
    let fixture = ConfigCommandFixture(label: "CompositionInterruptTests-parts")
    let capture = try AnswerCapture(label: "CompositionInterruptTests-parts-answer")
    let parked = Self.makeParkedComposer(label: "CompositionInterruptTests-parts")
    let run = try #require(
      try AcpAgentCommand.parseAsRoot(
        ["run", "--cwd", fixture.workspace.path, Self.promptText])
        as? AcpAgentCommand.Run)

    let result = try await run.perform(
      environment: fixture.makeStubEnvironment(),
      into: capture.writer,
      interruptedBy: Self.armed(after: parked.parked),
      composedBy: parked.compose)

    #expect(result.stopReason == .cancelled)
    let kept = try Data(
      contentsOf: ParkingDownloadLoader.partFileURL(in: parked.cacheDirectory))
    #expect(kept.count == ParkingDownloadLoader.partFileByteCount)
  }

  /// The composition window reports the interrupt as
  /// ``CompositionInterrupted`` and not as the resolution failure the
  /// wrapping would otherwise make of it.
  @Test
  func anInterruptedCompositionIsNotAResolutionFailure() async throws {
    let parked = Self.makeParkedComposer(label: "CompositionInterruptTests-reason")

    await #expect(throws: CompositionInterrupted.self) {
      try await InterruptibleComposition.run(
        interruptedBy: Self.armed(after: parked.parked), abandoning: { _ in }, parked.compose)
    }
  }

  // MARK: - SIGTERM during the download

  /// The value of a composition that stands for a live agent.
  private static let composedValue = "the composed agent"

  /// A `SIGTERM` during the download of `acp-agent run` cancels the
  /// composition, and the run throws the exit code of an end by a signal.
  /// The code goes to the failure path of ``AcpAgentCommand/main()``.
  ///
  /// The loader stops in the transfer until a cancel, so only the cancel
  /// can end it.
  @Test
  func aTerminationDuringTheDownloadEndsTheRunWithTheSignalEndCode() async throws {
    let fixture = ConfigCommandFixture(label: "CompositionInterruptTests-term-run")
    let capture = try AnswerCapture(label: "CompositionInterruptTests-term-run-answer")
    let parked = Self.makeParkedComposer(label: "CompositionInterruptTests-term-run")
    let run = try #require(
      try AcpAgentCommand.parseAsRoot(
        ["run", "--cwd", fixture.workspace.path, Self.promptText])
        as? AcpAgentCommand.Run)
    let environment = try fixture.makeStubEnvironment()

    let thrown = await #expect(throws: ExitCode.self) {
      _ = try await run.perform(
        environment: environment,
        into: capture.writer,
        interruptedBy: InterruptHandler.unwatched,
        terminatedBy: Self.terminated(after: parked.parked),
        composedBy: parked.compose)
    }

    #expect(thrown?.rawValue == Self.signalEndExitCode)
  }

  /// The composition window that `acp-agent acp` uses: a `SIGTERM` cancels
  /// the composition task, and the window throws the exit code of an end
  /// by a signal, not ``CompositionInterrupted``.
  @Test
  func aTerminatedCompositionCancelsTheDownloadAndThrowsTheSignalEndCode() async throws {
    let parked = Self.makeParkedComposer(label: "CompositionInterruptTests-term")
    let cancelled = CancelRecord()

    let thrown = await #expect(throws: ExitCode.self) {
      try await InterruptibleComposition.run(
        interruptedBy: InterruptHandler.unwatched,
        terminatedBy: Self.terminated(after: parked.parked),
        abandoning: { _ in }
      ) {
        do {
          return try await parked.compose()
        } catch {
          cancelled.record(Task.isCancelled)
          throw error
        }
      }
    }

    #expect(thrown?.rawValue == Self.signalEndExitCode)
    #expect(cancelled.wasCancelled)
  }

  /// A `SIGTERM` that arrives as the composition succeeds ends the window
  /// with the signal code, and the window gives the composition to the
  /// caller, which ends it: it holds a live agent (card `^30w4z4s`).
  ///
  /// The composition waits for the cancel and then succeeds, as a
  /// composition does that checks for no cancel in its last steps.
  @Test
  func aCompositionThatSucceedsAtATerminationGoesToTheCaller() async {
    let (arrivals, arrival) = AsyncStream<Void>.makeStream()
    let (abandoned, abandon) = AsyncStream<String>.makeStream()
    let (holds, hold) = AsyncStream<Never>.makeStream()
    defer { hold.finish() }

    let thrown = await #expect(throws: ExitCode.self) {
      try await InterruptibleComposition.run(
        interruptedBy: InterruptHandler.unwatched,
        terminatedBy: { TerminationWatch(arrivals: arrivals, disarm: {}) },
        abandoning: { value in
          abandon.yield(value)
        }
      ) {
        arrival.yield()
        // The stream gets no element: the wait ends at the cancel.
        await TestWait.guarding("the stream loop over _ in holds") {
          for await _ in holds {}
        }
        return Self.composedValue
      }
    }
    abandon.finish()

    #expect(thrown?.rawValue == Self.signalEndExitCode)
    let given = await abandoned.reduce(into: [String]()) { $0.append($1) }
    #expect(given == [Self.composedValue])
  }

  /// A composition no signal reaches runs to its end and is returned.
  @Test
  func anUnwatchedCompositionIsReturned() async throws {
    let composed = try await InterruptibleComposition.run(
      interruptedBy: InterruptHandler.unwatched, abandoning: { _ in }
    ) {
      try await CLICompositionFixture.make(
        loader: StubModelLoader(), label: "CompositionInterruptTests-clean")
    }

    #expect(composed.modelSource == .stub)
  }

  /// A watch whose first arrival is offered only once `parked` reports the
  /// download has stopped.
  ///
  /// The delay is what makes the case deterministic: an arrival offered at
  /// install time could reach a composition that has not started its
  /// transfer yet.
  ///
  /// - Parameter parked: The stream the loader reports the stop on.
  /// - Returns: The installer of that watch.
  private static func armed(after parked: AsyncStream<Void>) -> InterruptHandler.Installer {
    {
      let arrival = ScriptedArrival.after(
        { try await Self.awaitParkedDownload(parked) }, giving: InterruptHandler.firstArrival)
      return InterruptWatch(arrivals: arrival.arrivals, disarm: arrival.disarm)
    }
  }

  /// A `SIGTERM` watch whose one arrival is offered only once `parked`
  /// reports the download has stopped, for the reason ``armed(after:)``
  /// gives.
  ///
  /// - Parameter parked: The stream the loader reports the stop on.
  /// - Returns: The installer of that watch.
  private static func terminated(after parked: AsyncStream<Void>) -> TerminationHandler.Installer {
    ScriptedTerminationWatch.armed(after: { try await Self.awaitParkedDownload(parked) })
  }
}

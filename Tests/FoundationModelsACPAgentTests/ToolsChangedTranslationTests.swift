import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Synchronization
import TelemetryTestSupport
import Testing
import ULID

@testable import FoundationModelsACPAgent

/// The translator sends nothing for `SessionEvent.toolsChanged(names:)` (card ^cytn45c): ACP has
/// no update that gives the tool list of the model of a session, so the client sees no message.
/// The translator names the event in its record of an event that it does not send, and the event
/// does not fall to the arm of an unknown case.
@Suite struct ToolsChangedTranslationTests {
  /// The session of the projector.
  private static let session = SessionId(rawValue: "01M9TOOLSCHANGED0000000000")

  /// The record that the translator writes for an event that it does not send.
  private static let unsentEventMessage = "The translator sends nothing for a Router event."

  /// The count of the updates that a projector sends.
  private final class SentUpdates: Sendable {
    /// The count.
    let count = Mutex(0)
  }

  /// The names of the tools of the event.
  private static let names = ["searchTools", "runCode", "graphql"]

  /// Projects one `toolsChanged` event through a projector.
  ///
  /// - Parameter sent: Counts each update that the projector sends.
  private static func projectToolsChanged(sent: SentUpdates) async {
    let projector = SessionProjector(
      sessionId: session, parentSessionId: nil, modelName: syntheticModelName,
      send: { _ in sent.count.withLock { $0 += 1 } }, relay: nil, runCallJoins: RunCallJoinTable())
    let (outputs, input) = AsyncStream.makeStream(of: SessionOutput.self)
    let source = SessionProjector.Source(id: ULID.generate(), session: nil)
    await projector.attach(outputs, from: source)
    input.yield(SessionOutput(origin: .system, event: .toolsChanged(names: names)))
    input.finish()
    await projector.stop(after: [source.id])
  }

  /// The translator writes the record of an event that it does not send, with the case
  /// `toolsChanged`.
  @Test func aChangedToolListIsARecordedEventThatIsNotSent() async throws {
    let run = try await TelemetryCapture.run(forbidding: []) { context in
      await Self.projectToolsChanged(sent: SentUpdates())
      return TracedRun(sessionId: Self.session.rawValue, context: context)
    }

    let kinds = run.logRecords.filter { $0.message == Self.unsentEventMessage }.map {
      $0.metadata[ACPAgentTelemetry.LogMetadataKey.eventKind].map { "\($0)" }
    }
    #expect(kinds.contains("toolsChanged"), "\(kinds)")
  }

  /// The client gets no update for a changed tool list.
  @Test func aChangedToolListSendsNoUpdate() async {
    let sent = SentUpdates()

    await Self.projectToolsChanged(sent: sent)

    #expect(sent.count.withLock { $0 } == 0)
  }
}

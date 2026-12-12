import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsExtras
@testable import FoundationModelsRouter

/// One question that waits for the user in a fresh session of a scripted fixture. The relay of the
/// session carries the question to the client over the wire, as a tool question does. The client
/// holds it.
struct OpenQuestion {
  /// The wired fixture whose session holds the question.
  let fixture: ScriptedPromptFixture

  /// The id of the question.
  let elicitationId: ULID

  /// The relay of the session, which carries the question.
  let relay: ElicitationRelay

  /// The round trip of the relay. It ends when the question ends.
  private let roundTrip: Task<Void, Never>

  /// Opens one question in a fresh session and waits until the client
  /// holds it.
  ///
  /// A relayed copy of a child question would wait here for the claim of a child session, which
  /// this fixture does not have. So the call releases the copies of the session
  /// (``ElicitationClaims/release(owner:)``), and a relayed copy goes to the client.
  ///
  /// - Parameters:
  ///   - label: The directory label of the calling test.
  ///   - answerDelivery: The delivery that the session reports for the
  ///     answer, or `nil` for the delivery of the real session.
  ///   - tapsWire: Whether a `WireTap` stands on the client end of the fixture.
  ///   - makeRequest: Makes the question from its id.
  /// - Returns: The open question.
  /// - Throws: Whatever the wiring or the wait throws.
  static func open(
    label: String, answerDelivery: ElicitationAnswerDelivery? = nil, tapsWire: Bool = false,
    _ makeRequest: (ULID) throws -> ElicitationRequest
  ) async throws -> OpenQuestion {
    let fixture = try await ScriptedPromptFixture.make(
      script: [], label: label, tapsWire: tapsWire, resolvesRequests: true)
    let entry = try #require(await fixture.harness.agent.sessions[fixture.sessionId])
    let relay = try #require(entry.projector.relay)
    fixture.harness.agent.elicitationClaims.release(owner: fixture.sessionId)
    let session = CloseCountingRoutedSession(wrapping: entry.session)
    await session.setAnswerDelivery(answerDelivery)
    let elicitationId = ULID()
    let event = OperationEvent(
      tool: "elicitor", op: "elicit", correlationID: "open-question", kind: .elicitation,
      detail: "",
      elicitation: try makeRequest(elicitationId))
    let roundTrip = Task { await relay.relay(event, on: session) }
    let clientSession = fixture.session
    try await ObservedValue.wait(for: "the question reaches the client") {
      !clientSession.pendingElicitations.isEmpty
    }
    return OpenQuestion(
      fixture: fixture, elicitationId: elicitationId, relay: relay, roundTrip: roundTrip)
  }

  /// Ends the question with a cancel of the client, and waits until the
  /// relay is done with it.
  func cancel() async {
    await resolveAll { $0.cancelElicitation($1) }
  }

  /// Accepts the question at the client, and waits until the round trip of
  /// the relay returns.
  func accept() async {
    await resolveAll { $0.acceptElicitation($1) }
  }

  /// Answers each pending question at the client, on the main actor. It waits until the round
  /// trip of the relay returns.
  ///
  /// - Parameter resolve: The client call that answers one question. It
  ///   gets the client session and the id of the pending question.
  private func resolveAll(
    _ resolve:
      @escaping @MainActor @Sendable (SessionModel, FoundationModelsACPClient.PendingElicitation.ID)
      -> Void
  ) async {
    let clientSession = fixture.session
    await MainActor.run {
      for pending in clientSession.pendingElicitations {
        resolve(clientSession, pending.id)
      }
    }
    await roundTrip.value
  }

  /// The message of the default requests.
  static let defaultMessage = "Which colour do you want?"

  /// The link of the default URL-mode request.
  static let defaultLink = "https://example.com/sign-in"

  /// The name of the one form field of the default form request.
  static let defaultField = "answer"

  /// A URL-mode request.
  ///
  /// - Parameters:
  ///   - elicitationId: The id the request carries.
  ///   - message: The message of the request.
  ///   - link: The link of the request.
  /// - Returns: The request.
  /// - Throws: When `link` does not parse as a URL.
  static func makeURLRequest(
    elicitationId: ULID = ULID(), message: String = defaultMessage, link: String = defaultLink
  ) throws -> ElicitationRequest {
    ElicitationRequest(
      message: message, elicitationId: elicitationId,
      url: try #require(URL(string: link)))
  }

  /// A form-mode request with one required string field.
  ///
  /// - Parameters:
  ///   - elicitationId: The id the request carries.
  ///   - message: The message of the request.
  ///   - field: The name of the field.
  /// - Returns: The request.
  static func makeFormRequest(
    elicitationId: ULID = ULID(), message: String = defaultMessage, field: String = defaultField
  ) -> ElicitationRequest {
    ElicitationRequest(
      message: message,
      elicitationId: elicitationId,
      requestedSchema: ElicitationRequestedSchema(
        properties: [field: .string(ElicitationStringSchema())],
        required: [field]))
  }
}

import FoundationModelsACP
import FoundationModelsExtras
import Testing
import ULID

@testable import FoundationModelsACPAgent

/// The coded refusals of the session directory that a client can act on (Router 21a93adc): a
/// restore of a session whose move to the Trash runs, and a change of a session that another
/// request restores now. Each comes only from a race of two requests, and the Router gives no
/// seam that holds one request for a test of the agent, so this suite proves the map of each
/// error. A resume of a session that is in the Trash already restores it, with no refusal.
@Suite struct SessionDirectoryRefusalTests {
  /// The session of the request.
  private static let sessionId = SessionId(rawValue: ULID().ulidString)

  /// The code in `data` of a refusal.
  ///
  /// - Parameter error: The error of the directory.
  /// - Returns: The code, or `nil` for no refusal.
  private static func code(of error: SessionDirectoryError) -> String? {
    RoutedACPAgent.directoryRefusal(error, sessionId: sessionId).flatMap {
      ExtensionMeta.payload(String.self, in: $0.data, member: "code")
    }
  }

  /// A session that another request restores or changes now gives `LIVE_SESSION`.
  @Test func aLiveSessionGivesTheLiveSessionCode() {
    #expect(Self.code(of: .liveSession(ULID())) == RoutedACPAgent.liveSessionCode)
  }

  /// A session in the Trash gives `TRASHED_SESSION`.
  @Test func aTrashedSessionGivesTheTrashedSessionCode() {
    #expect(Self.code(of: .trashedSession(ULID())) == RoutedACPAgent.trashedSessionCode)
  }

  /// Each other error of the directory gives no refusal: the caller keeps its own answer.
  @Test func anotherErrorGivesNoRefusal() {
    let refusal = RoutedACPAgent.directoryRefusal(
      SessionDirectoryError.noLauncher, sessionId: Self.sessionId)

    #expect(refusal == nil)
  }
}

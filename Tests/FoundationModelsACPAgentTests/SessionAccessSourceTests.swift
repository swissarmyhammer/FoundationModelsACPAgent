import FoundationModelsACP
import Testing

@testable import FoundationModelsACPAgent

/// The access of a client to the changes of a session follows the connection
/// table at each event (^hay96a5). The table is the `SessionAccessSource` of
/// the `sessions` and the `snapshots` endpoints: a client sees the sessions
/// that it owns and the sessions that it started, and the started-by record
/// stays after a take. A connection that closed, or that the table does not
/// know, sees no session.
@Suite struct SessionAccessSourceTests {
  /// An external connection, a device of the user, and two sessions.
  private static let external = ConnectionId(rawValue: "access-external")
  private static let device = ConnectionId(rawValue: "access-device")
  private static let started = SessionId(rawValue: "access-started")
  private static let resumed = SessionId(rawValue: "access-resumed")

  // MARK: - The rule of the table

  /// A connection sees the sessions that it owns and the sessions that it
  /// started.
  @Test func aConnectionSeesItsOwnedAndItsStartedSessions() {
    let table = Self.table()

    #expect(table.sessions(ofClient: Self.external.rawValue) == [
      Self.started.rawValue, Self.resumed.rawValue,
    ])
  }

  /// A take of a session that the connection only owned removes it; a take
  /// of a session that the connection started keeps it, because the
  /// started-by record stays.
  @Test func aTakeRemovesAnOwnedSessionAndKeepsAStartedSession() {
    let table = Self.table()

    #expect(table.take(Self.resumed, by: Self.device))
    #expect(table.take(Self.started, by: Self.device))

    #expect(table.sessions(ofClient: Self.external.rawValue) == [Self.started.rawValue])
  }

  /// A connection that closed sees no session, also the sessions that it
  /// started, and a connection that the table does not know sees none.
  @Test func aClosedOrUnknownConnectionSeesNoSession() {
    let table = Self.table()

    table.remove(Self.external)

    #expect(table.sessions(ofClient: Self.external.rawValue).isEmpty)
    #expect(table.sessions(ofClient: "access-unknown").isEmpty)
    #expect(table.starter(of: Self.started) == Self.external)
  }

  // MARK: - Helpers

  /// A table with an external connection that started ``started`` and owns
  /// ``resumed``, which it did not start, and a device of the user.
  ///
  /// - Returns: The table.
  private static func table() -> ConnectionTable {
    let table = ConnectionTable()
    table.add(nil, id: external, trust: .external)
    table.add(nil, id: device, trust: .userDevice)
    table.recordStart(of: started, by: external)
    #expect(table.take(resumed, by: external))
    return table
  }
}

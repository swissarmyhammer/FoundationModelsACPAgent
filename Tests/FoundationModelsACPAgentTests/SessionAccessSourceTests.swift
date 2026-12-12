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
  /// Two connections and two sessions.
  private static let starter = ConnectionId(rawValue: "access-starter")
  private static let taker = ConnectionId(rawValue: "access-taker")
  private static let started = SessionId(rawValue: "access-started")
  private static let resumed = SessionId(rawValue: "access-resumed")

  // MARK: - The rule of the table

  /// A connection sees the sessions that it owns and the sessions that it
  /// started.
  @Test func aConnectionSeesItsOwnedAndItsStartedSessions() {
    let table = Self.table()

    #expect(table.sessions(ofClient: Self.starter.rawValue) == [
      Self.started.rawValue, Self.resumed.rawValue,
    ])
  }

  /// A take of a session that the connection only owned removes it; a take
  /// of a session that the connection started keeps it, because the
  /// started-by record stays.
  @Test func aTakeRemovesAnOwnedSessionAndKeepsAStartedSession() {
    let table = Self.table()

    table.take(Self.resumed, by: Self.taker)
    table.take(Self.started, by: Self.taker)

    #expect(table.sessions(ofClient: Self.starter.rawValue) == [Self.started.rawValue])
  }

  /// A connection that closed sees no session, also the sessions that it
  /// started, and a connection that the table does not know sees none.
  @Test func aClosedOrUnknownConnectionSeesNoSession() {
    let table = Self.table()

    table.remove(Self.starter)

    #expect(table.sessions(ofClient: Self.starter.rawValue).isEmpty)
    #expect(table.sessions(ofClient: "access-unknown").isEmpty)
    #expect(table.starter(of: Self.started) == Self.starter)
  }

  // MARK: - Helpers

  /// A table with a connection that started ``started`` and owns
  /// ``resumed``, which it did not start, and a second connection.
  ///
  /// - Returns: The table.
  private static func table() -> ConnectionTable {
    let table = ConnectionTable()
    table.add(nil, id: starter, trust: .userDevice)
    table.add(nil, id: taker, trust: .userDevice)
    table.recordStart(of: started, by: starter)
    table.take(resumed, by: starter)
    return table
  }
}

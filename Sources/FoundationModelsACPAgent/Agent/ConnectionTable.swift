import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRouter
import Synchronization

/// The id of one client connection of the agent (ACPA-5, D120 a).
///
/// ACP v2 names the connection on each call: the HTTP transport gives an
/// `Acp-Connection-Id` at `initialize`. A transport with no connection header
/// (stdio, `InMemoryTransport`) gets an id from the agent at its bind, so each
/// transport takes one path. The id never comes from the client.
public struct ConnectionId: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
  /// The id as text.
  public let rawValue: String

  /// Makes an id from its text.
  ///
  /// - Parameter rawValue: The id as text.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  /// The id as text.
  public var description: String {
    rawValue
  }

  /// The caller of the `Agent` methods of ``RoutedACPAgent`` itself: a test
  /// or an in-process host that calls the agent with no wire, or a wire
  /// whose factory gives the agent and not a ``RoutedACPConnection``. Its
  /// row has no outbound path, so nothing goes out to it.
  public static let direct = ConnectionId(rawValue: "direct")

  /// Mints the id of a new connection: a new ULID, thus unique in the
  /// process.
  ///
  /// - Returns: The new id.
  static func make() -> ConnectionId {
    ConnectionId(rawValue: ULID().ulidString)
  }

  /// The id of a connection that the agent binds: the `Acp-Connection-Id`
  /// that its transport gives, or a new id when the transport has no
  /// connection header (ACPA-5a).
  ///
  /// - Parameter info: The connection information of the transport, or
  ///   `nil` when it has none.
  /// - Returns: The id.
  static func make(for info: ACPConnectionInfo?) -> ConnectionId {
    info.map { ConnectionId(rawValue: $0.id.rawValue) } ?? make()
  }
}

/// The trust of one connection (D120 b): `userDevice` for the in-process UI
/// and a token of a device of the user, `external` for any other token. The
/// credential of the connection gives it, never the client.
public typealias ConnectionTrust = GraphQLViewer.Trust

extension ConnectionTrust {
  /// The trust that the credential of a connection gives (ACPA-5b,
  /// D120 b), never what the client says.
  ///
  /// A transport with no connection header (stdio, `InMemoryTransport`)
  /// serves the in-process UI or the local CLI, so it is `userDevice`. A
  /// transport with a connection header (HTTP) is `userDevice` only when
  /// its bearer token is one of the tokens of a device of the user that
  /// the host gave; any other token, or no token, is `external`.
  ///
  /// - Parameters:
  ///   - info: The connection information of the transport, or `nil` when
  ///     it has none.
  ///   - userDeviceTokens: The bearer tokens of the devices of the user.
  init(credentialOf info: ACPConnectionInfo?, userDeviceTokens: Set<String>) {
    guard let info else {
      self = .userDevice
      return
    }
    let isUserDevice = info.bearerToken.map(userDeviceTokens.contains) ?? false
    self = isUserDevice ? .userDevice : .external
  }
}

/// One row of the ``ConnectionTable``: what the agent knows of one
/// connection.
struct ConnectionRow: Sendable {
  /// The trust of the connection.
  let trust: ConnectionTrust

  /// The outbound path of the connection: the requests and the
  /// notifications of the agent to the client go through it. `nil` for
  /// ``ConnectionId/direct`` and after the release of the connection.
  ///
  /// The row keeps the connection weakly. The connection keeps the agent
  /// strongly through the ``RoutedACPConnection`` that its factory built,
  /// and a strong reference back would make a cycle that a closed
  /// connection never breaks (task `^173qn8n`). The caller of
  /// `AgentSideConnection.init` keeps the connection for as long as it
  /// serves.
  weak var connection: AgentSideConnection?

  /// The client capabilities that the `initialize` of this connection
  /// read, or `nil` before its first `initialize`.
  var clientCapabilities: NegotiatedClientCapabilities?

  /// The person that the connection acts as, or `nil` before its first
  /// `initialize` (``ConnectionTable/recordActorClaim(_:of:)``).
  var actor: GraphQLActor?
}

/// The local user of the agent process: the person of a `userDevice`
/// connection that claims no identity.
///
/// The in-process UI and stdio are the same OS user as the agent, so this
/// person is correct for them, and an old client that sends no claim keeps
/// working. The value is injected so that a test does not depend on the
/// machine.
struct LocalUser: Sendable, Equatable {
  /// The account name, as `NSUserName()` gives it.
  let userName: String

  /// The full name, as `NSFullUserName()` gives it.
  let fullName: String

  /// The user of this process.
  static var current: LocalUser {
    LocalUser(userName: NSUserName(), fullName: NSFullUserName())
  }

  /// The actor of the user: the id is `local/<userName>`.
  var actor: GraphQLActor {
    GraphQLActor(id: "local/\(userName)", name: fullName)
  }
}

/// The outbound path of a session: the connection that its requests and
/// notifications go out on, with the client capabilities of that
/// connection.
struct ClientPath: Sendable {
  /// The connection.
  let connection: AgentSideConnection

  /// The client capabilities of the connection. A connection with no
  /// `initialize` reads as "supports nothing".
  let capabilities: NegotiatedClientCapabilities
}

/// The connection table of the agent (ACPA-5, D120): one row for each
/// connection, the owner of each session, and the connection that started
/// each session.
///
/// The agent is one instance for all its connections, as a listener, and it
/// keys its state by these ids. A `Mutex` holds the table outside actor
/// isolation, because the factory closure of `AgentSideConnection` is
/// synchronous and adds the row of its connection during the construction of
/// the connection, and because each outbound path reads the table from a
/// synchronous sink.
///
/// The owner record and the started-by record are in memory only (D120 e):
/// after a restart no session has an owner until a client takes it.
final class ConnectionTable: SessionAccessSource {
  /// The rows, the owners and the starters.
  private struct State {
    /// The rows, keyed by the connection id.
    var rows: [ConnectionId: ConnectionRow]

    /// The owner of each session (D11): the connection that its updates
    /// and its requests for the user go out on. `session/new` sets it,
    /// and a `session/resume` that takes the session changes it.
    var owners: [SessionId: ConnectionId] = [:]

    /// The connection that started each session with `session/new`.
    /// The visibility rule of an `external` viewer reads it (ACPA-13).
    /// A take does not change it.
    var starters: [SessionId: ConnectionId] = [:]

    /// The hold of a hot resume, keyed by the session of the owner record
    /// that the take changed (``SessionResumeHold``). A later take of the
    /// session, and the close of its owner, end it.
    var holds: [SessionId: SessionResumeHold] = [:]
  }

  /// The table, under its lock.
  private let state: Mutex<State>

  /// The person of a `userDevice` connection with no valid claim.
  private let localUser: LocalUser

  /// The parent links of the sessions. A nested session has no owner
  /// record: it has the owner of its parent, so a take of the parent, and
  /// the close of the connection of the parent, reach it with no further
  /// step. The table reads the links here and keeps no copy of them.
  let tree: SessionTree

  /// Makes the table with the row of ``ConnectionId/direct`` only. The
  /// direct caller is in process, thus `userDevice`.
  ///
  /// - Parameter tree: The parent links that the owner lookup reads.
  /// - Parameter localUser: The person of a `userDevice` connection that
  ///   claims no identity.
  init(tree: SessionTree = SessionTree(), localUser: LocalUser = .current) {
    self.tree = tree
    self.localUser = localUser
    let direct = ConnectionRow(trust: .userDevice, connection: nil)
    state = Mutex(State(rows: [.direct: direct]))
  }

  /// Adds the row of a new connection.
  ///
  /// - Parameters:
  ///   - connection: The outbound path of the connection, or `nil` for a
  ///     row that has none (a test of the table).
  ///   - id: The id of the connection.
  ///   - trust: The trust of the connection.
  func add(_ connection: AgentSideConnection?, id: ConnectionId, trust: ConnectionTrust) {
    let row = ConnectionRow(trust: trust, connection: connection)
    state.withLock { $0.rows[id] = row }
  }

  /// Removes the row of a closed connection, and frees each session that
  /// it owns (D120 d): the session then has no owner, and any connection
  /// that can take it may take it. The started-by record stays.
  ///
  /// - Parameter id: The id of the connection.
  func remove(_ id: ConnectionId) {
    let ended = state.withLock { state -> [SessionResumeHold] in
      state.rows.removeValue(forKey: id)
      let freed = state.owners.filter { $0.value == id }.keys
      state.owners = state.owners.filter { $0.value != id }
      return freed.compactMap { state.holds.removeValue(forKey: $0) }
    }
    for hold in ended {
      hold.discard()
    }
  }

  /// Records the client capabilities of the `initialize` of a connection.
  /// A connection with no row (it closed) records nothing.
  ///
  /// - Parameters:
  ///   - capabilities: The capabilities that `initialize` read.
  ///   - id: The id of the connection.
  func recordClientCapabilities(_ capabilities: NegotiatedClientCapabilities, of id: ConnectionId) {
    state.withLock { $0.rows[id]?.clientCapabilities = capabilities }
  }

  /// Records the person that a connection acts as, from the claim of its
  /// `initialize`. The credential decides, never the client:
  ///
  /// - `userDevice` with a claim: the claimed actor.
  /// - `userDevice` with no claim, or a claim that did not decode: the
  ///   local user of the agent process.
  /// - `external`: always `external/<id>`, whatever the claim says.
  /// - ``ConnectionId/direct`` and a connection with no row: no actor.
  ///
  /// A later `initialize` of the same connection replaces the actor: the
  /// last claim wins.
  ///
  /// - Parameters:
  ///   - claim: The actor of the `_meta` of `initialize`, or `nil`.
  ///   - id: The id of the connection.
  func recordActorClaim(_ claim: GraphQLActor?, of id: ConnectionId) {
    guard id != .direct else { return }
    state.withLock { state in
      guard let trust = state.rows[id]?.trust else { return }
      switch trust {
      case .userDevice:
        state.rows[id]?.actor = claim ?? localUser.actor
      case .external:
        state.rows[id]?.actor = GraphQLActor(
          id: "external/\(id.rawValue)", name: "External client \(id.rawValue)")
      }
    }
  }

  /// The client capabilities of a connection.
  ///
  /// - Parameter id: The id of the connection.
  /// - Returns: The capabilities of its `initialize`, or `nil` before its
  ///   first `initialize` or when the table has no such row.
  func clientCapabilities(of id: ConnectionId) -> NegotiatedClientCapabilities? {
    state.withLock { $0.rows[id]?.clientCapabilities }
  }

  /// The outbound path of a connection.
  ///
  /// - Parameter id: The id of the connection.
  /// - Returns: The connection and its capabilities, or `nil` when the row
  ///   has no outbound path or the table has no such row.
  func path(of id: ConnectionId) -> ClientPath? {
    state.withLock { Self.path(of: id, in: $0) }
  }

  /// Records the start of a session by `session/new`: the connection of
  /// the request owns the session and is its starter.
  ///
  /// - Parameters:
  ///   - sessionId: The new session.
  ///   - id: The id of the connection that started it.
  func recordStart(of sessionId: SessionId, by id: ConnectionId) {
    state.withLock { state in
      state.owners[sessionId] = id
      state.starters[sessionId] = id
    }
  }

  /// Takes a session for a connection (D120 c): the connection becomes
  /// the owner, and the old owner gets no more outbound traffic of the
  /// session (its updates and its requests for the user). A session with no
  /// owner, or one that the connection owns already, can be taken by any
  /// connection. An `external` connection cannot take a session that
  /// another connection owns; a `userDevice` connection can. The check and
  /// the change are one locked step, so two takes cannot both win.
  ///
  /// The owner is a rule for outbound traffic only. No inbound request is
  /// compared with the owner: the old owner, and each other connection that
  /// knows the session id, can still call each method on the session (a
  /// decision of the user, 2026-12-07, "Keep it as today"; the README
  /// section "Design decisions").
  ///
  /// A take can hold the live updates of the session and of the sessions
  /// nested in it (``SessionResumeHold``). The take ends the hold of an
  /// earlier take, because the new owner gets its own replay.
  ///
  /// - Parameters:
  ///   - sessionId: The session to take.
  ///   - id: The id of the connection that takes it.
  ///   - hold: The hold of the live updates of the tree, or `nil` for none.
  /// - Returns: `false` when the rule refuses the take; the owner and the
  ///   hold then do not change.
  func take(_ sessionId: SessionId, by id: ConnectionId, holding hold: SessionResumeHold? = nil)
    -> Bool
  {
    let outcome = state.withLock { state -> (taken: Bool, ended: SessionResumeHold?) in
      let owner = state.owners[sessionId]
      let trust = state.rows[id]?.trust ?? .external
      guard owner == nil || owner == id || trust == .userDevice else {
        return (false, nil)
      }
      state.owners[sessionId] = id
      let ended = state.holds.removeValue(forKey: sessionId)
      state.holds[sessionId] = hold
      return (true, ended)
    }
    outcome.ended?.discard()
    return outcome.taken
  }

  /// Ends the record of a hold that its resume released. A hold that a
  /// later take replaced is not in the table, so nothing changes then.
  ///
  /// - Parameters:
  ///   - hold: The released hold.
  ///   - sessionId: The session that the take of the hold changed.
  func removeHold(_ hold: SessionResumeHold, of sessionId: SessionId) {
    state.withLock { state in
      guard state.holds[sessionId] === hold else {
        return
      }
      state.holds.removeValue(forKey: sessionId)
    }
  }

  /// The owner of a session. A nested session has the owner of its parent:
  /// the owner record of the nearest session, from the session up through
  /// its ancestors in the ``tree``, that has one. The session has no owner
  /// when none of them has one.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The id of the owner connection, or `nil` when the session
  ///   has no owner.
  func owner(of sessionId: SessionId) -> ConnectionId? {
    let lineage = lineage(of: sessionId)
    return state.withLock { Self.owner(in: $0, along: lineage) }
  }

  /// The session and its ancestors, the session first and the root last.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The sessions whose owner record can give the owner.
  private func lineage(of sessionId: SessionId) -> [SessionId] {
    [sessionId] + tree.ancestors(of: sessionId).reversed()
  }

  /// The first owner record along a lineage.
  ///
  /// - Parameters:
  ///   - state: The table.
  ///   - lineage: The sessions to look at, the nearest first.
  /// - Returns: The owner of the nearest session that has one, or `nil`.
  private static func owner(in state: State, along lineage: [SessionId]) -> ConnectionId? {
    nearestRecord(in: state, along: lineage).flatMap { state.owners[$0] }
  }

  /// The session whose owner record gives the owner of a lineage: the
  /// nearest session along the lineage that has an owner record. This is
  /// the one definition of the rule, so ``owner(of:)`` and
  /// ``route(forSession:)`` always name the same owner.
  ///
  /// - Parameters:
  ///   - state: The table.
  ///   - lineage: The sessions to look at, the nearest first.
  /// - Returns: The nearest session that has an owner record, or `nil`.
  private static func nearestRecord(in state: State, along lineage: [SessionId]) -> SessionId? {
    lineage.first { state.owners[$0] != nil }
  }

  /// The connection that started a session with `session/new`.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The id of the starter, or `nil` when no connection of this
  ///   process started the session.
  func starter(of sessionId: SessionId) -> ConnectionId? {
    state.withLock { $0.starters[sessionId] }
  }

  /// The viewer of one GraphQL call of a connection (ACPA-13, EXTRAS-5):
  /// the id and the trust of the connection, the sessions that it owns,
  /// the sessions that any connection owns, and the sessions that it
  /// started. One locked read gives all of them, so the sets agree.
  ///
  /// A connection with no row (it closed, or the table does not know it)
  /// has no viewer: its caller is not known, and the tunnel refuses its call
  /// with `UNKNOWN_CALLER` before the endpoint (the user's rule "the gate
  /// fails closed"; card `^xh0zmsz`).
  ///
  /// - Parameter id: The id of the connection of the call.
  /// - Returns: The viewer, or `nil` for a connection with no row.
  func viewer(of id: ConnectionId) -> GraphQLViewer? {
    state.withLock { state in
      guard let row = state.rows[id] else {
        return nil
      }
      return GraphQLViewer(
        clientId: id.rawValue,
        trust: row.trust,
        ownedSessions: Self.sessions(in: state.owners, of: id),
        clientOwnedSessions: Set(state.owners.keys.map(\.rawValue)),
        startedSessions: Self.sessions(in: state.starters, of: id),
        actor: row.actor)
    }
  }

  /// The sessions of a client now, for the access check of each event of a
  /// subscription of the `sessions` and `snapshots` endpoints
  /// (`SessionAccessSource`): the sessions that the connection owns, and the
  /// sessions that it started (the started-by record stays after a take). It
  /// is the same rule as the owned and the started sets of
  /// ``viewer(of:)``. A connection with no row (it closed, or the table does
  /// not know it) has the empty set, so a subscription of a closed connection
  /// gets no more events.
  ///
  /// - Parameter clientID: The `clientId` of the viewer of the subscription.
  /// - Returns: The ids of the sessions.
  func sessions(ofClient clientID: String) -> Set<String> {
    let id = ConnectionId(rawValue: clientID)
    return state.withLock { state in
      guard state.rows[id] != nil else {
        return []
      }
      return Self.sessions(in: state.owners, of: id).union(Self.sessions(in: state.starters, of: id))
    }
  }

  /// The ids of the sessions that a record gives to one connection.
  ///
  /// - Parameters:
  ///   - record: The owners or the starters.
  ///   - id: The id of the connection.
  /// - Returns: The ids of the sessions whose entry is `id`.
  private static func sessions(in record: [SessionId: ConnectionId], of id: ConnectionId) -> Set<
    String
  > {
    Set(record.filter { $0.value == id }.keys.map(\.rawValue))
  }

  /// The outbound path of a session: the path of its owner.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The path, or `nil` when the session has no owner or its
  ///   owner has no outbound path.
  func path(forSession sessionId: SessionId) -> ClientPath? {
    let lineage = lineage(of: sessionId)
    return state.withLock { state in
      Self.owner(in: state, along: lineage).flatMap { Self.path(of: $0, in: state) }
    }
  }

  /// Where the live updates of a session go: its owner, and the hold of a
  /// hot resume of the owner record that gives the owner. The owner and
  /// the hold come from one locked read, so they agree.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The route, or `nil` when the session has no owner.
  func route(forSession sessionId: SessionId) -> SessionUpdateRoute? {
    let lineage = lineage(of: sessionId)
    return state.withLock { state in
      guard let record = Self.nearestRecord(in: state, along: lineage),
        let owner = state.owners[record]
      else {
        return nil
      }
      return SessionUpdateRoute(owner: owner, hold: state.holds[record])
    }
  }

  /// The outbound path of a row in `state`.
  ///
  /// - Parameters:
  ///   - id: The id of the connection.
  ///   - state: The table.
  /// - Returns: The path, or `nil` when the row has no outbound path or the
  ///   table has no such row.
  private static func path(of id: ConnectionId, in state: State) -> ClientPath? {
    guard let row = state.rows[id], let connection = row.connection else {
      return nil
    }
    return ClientPath(
      connection: connection,
      capabilities: row.clientCapabilities
        ?? NegotiatedClientCapabilities(reading: ClientCapabilities()))
  }
}

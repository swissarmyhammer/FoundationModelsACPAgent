import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The `changes` subscription of the `settings` endpoint (ACPA-17, EXTRAS-9
/// rule 9): one event for each change of the store, from a mutation and from
/// an outside write, with the cursor and the time of the change and the
/// dotted key paths that it added, changed and removed; the `cursor` query
/// and `changes(after:)`, which resumes after a cursor or gives
/// `RESYNC_REQUIRED`; and a subscription that lives on when the store stops
/// for the close of a different connection.
@Suite struct SettingsSubscriptionTests {
  /// The value of `compaction.trigger` that a mutation sets.
  private static let mutationTrigger = 0.7

  /// The value of `compaction.trigger` that the session file holds first.
  private static let sessionTrigger = 0.9

  /// The value of `compaction.trigger` that an outside write sets.
  private static let outsideTrigger = 0.8

  /// A session `config.yaml` that sets `compaction.trigger` to
  /// ``sessionTrigger``.
  private static let sessionTriggerYAML = "compaction:\n  trigger: \(sessionTrigger)\n"

  /// A session `config.yaml` that sets `compaction.trigger` to
  /// ``outsideTrigger``.
  private static let outsideTriggerYAML = "compaction:\n  trigger: \(outsideTrigger)\n"

  /// A session `config.yaml` that does not parse: its second line has a
  /// second mapping value.
  private static let badYAML = "compaction:\n  trigger: bad: x\n"

  /// The line of ``badYAML`` that the parser names.
  private static let badYAMLLine = 2

  /// The id of `compaction.trigger` in `added`, `changed` and `removed`.
  private static let triggerID = SettingsGraphFixture.triggerKeyPath.joined(separator: ".")

  /// One event of the subscription, as a test reads it.
  private struct ChangeEvent: Equatable {
    /// The `SettingLevel` name of the level that changed.
    var level: String

    /// The working directory of a session level, or `nil` for the user
    /// level.
    var cwd: String?

    /// The changed key path, or `nil` for an outside change.
    var keyPath: [String]?

    /// The dotted key paths that the change added.
    var added: [String] = []

    /// The dotted key paths that the change changed.
    var changed: [String] = []

    /// The dotted key paths that the change removed.
    var removed: [String] = []

    /// Reads the next event of a subscription.
    ///
    /// - Parameter iterator: The iterator of the response of each event.
    /// - Returns: The event.
    /// - Throws: A failed requirement when the stream ends or the
    ///   response has no `changes` object.
    static func next(of iterator: inout AsyncThrowingStream<String, Error>.AsyncIterator)
      async throws
      -> ChangeEvent
    {
      try ChangeEvent(await nextObject(of: &iterator))
    }

    /// Reads the `changes` object of the next event of a subscription.
    ///
    /// - Parameter iterator: The iterator of the response of each event.
    /// - Returns: The object.
    /// - Throws: A failed requirement when the stream ends or the
    ///   response has no `changes` object.
    static func nextObject(of iterator: inout AsyncThrowingStream<String, Error>.AsyncIterator)
      async throws
      -> [String: Any]
    {
      let text = try #require(
        try await iterator.nextWithDeadline("the next element of iterator"),
        "the subscription ended")
      return try GraphQLReply(text).object("changes")
    }

    /// Makes the event of a `changes` object.
    ///
    /// - Parameter change: The object.
    /// - Throws: A failed requirement when the object has no level.
    init(_ change: [String: Any]) throws {
      level = try #require(change["level"] as? String)
      cwd = change["cwd"] as? String
      keyPath = change["keyPath"] as? [String]
      added = change["added"] as? [String] ?? []
      changed = change["changed"] as? [String] ?? []
      removed = change["removed"] as? [String] ?? []
    }

    /// Makes an event that a test expects.
    ///
    /// - Parameters:
    ///   - level: The `SettingLevel` name of the level that changed.
    ///   - cwd: The working directory of a session level, or `nil`.
    ///   - keyPath: The changed key path, or `nil` for an outside change.
    ///   - added: The dotted key paths that the change added.
    ///   - changed: The dotted key paths that the change changed.
    ///   - removed: The dotted key paths that the change removed.
    init(
      level: String, cwd: String?, keyPath: [String]?, added: [String] = [], changed: [String] = [],
      removed: [String] = []
    ) {
      self.level = level
      self.cwd = cwd
      self.keyPath = keyPath
      self.added = added
      self.changed = changed
      self.removed = removed
    }
  }

  // MARK: - Events

  /// A mutation sends one event that names its level and its key path. The
  /// key had no value, thus the key path is in `added`.
  @Test func aMutationSendsAChange() async throws {
    let fixture = try SettingsGraphFixture(label: "subscription-mutation")
    var changes = try await fixture.changes(cwd: fixture.firstDirectory)

    _ = try await fixture.set(
      .number(Number(Self.mutationTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory)

    #expect(
      try await ChangeEvent.next(of: &changes)
        == ChangeEvent(
          level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory.path,
          keyPath: SettingsGraphFixture.triggerKeyPath, added: [Self.triggerID]))
  }

  /// An outside write of the session file sends one event with no key
  /// path, whose `changed` names the key that the write changed. The
  /// subscription watches the session level of its working directory, also
  /// when no call read that level before.
  @Test func anOutsideFileChangeSendsAChange() async throws {
    let fixture = try SettingsGraphFixture(label: "subscription-outside")

    _ = try await Self.writeOutside(
      Self.outsideTriggerYAML, in: fixture, changed: [Self.triggerID])
  }

  /// A subscription with no working directory gives the changes of the
  /// user level only. A session level change comes first and the
  /// subscription does not send it, thus the first event is the event of
  /// the user level change that a call with no `cwd` made.
  @Test func aSubscriptionWithNoWorkingDirectoryGivesTheUserLevelChanges()
    async throws
  {
    let fixture = try SettingsGraphFixture(label: "subscription-user")
    var changes = try await fixture.changes(cwd: nil)

    _ = try await fixture.set(
      .number(Number(Self.sessionTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory)
    _ = try await fixture.set(
      .number(Number(Self.mutationTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(
      try await ChangeEvent.next(of: &changes)
        == ChangeEvent(
          level: SettingsGraphFixture.userLevel, cwd: nil,
          keyPath: SettingsGraphFixture.triggerKeyPath,
          added: [Self.triggerID]))
  }

  /// Two clients subscribe, and each one gets the event of a mutation. The
  /// first client leaves, and the watch of the store stops
  /// (`stopWatching()`, as `closeOpenSessions()` does). The
  /// subscription of the second client does not end: the store reads its
  /// levels again and sends one event with no key path for each level, with
  /// no id because no key differs from before the stop. Then it sends the
  /// event of a clear and the event of an outside write.
  @Test func aSubscriptionLivesOnWhenADifferentConnectionCloses()
    async throws
  {
    let fixture = try SettingsGraphFixture(label: "subscription-two-clients")
    let sessionRoot = try fixture.sessionRoot(of: fixture.firstDirectory)
    try ConfigFileFixture.write(Self.sessionTriggerYAML, in: sessionRoot)
    var first: AsyncThrowingStream<String, Error>.AsyncIterator? =
      try await fixture.changes(cwd: fixture.firstDirectory)
    var second = try await fixture.changes(cwd: fixture.firstDirectory)
    let userChange = ChangeEvent(
      level: SettingsGraphFixture.userLevel, cwd: nil, keyPath: SettingsGraphFixture.triggerKeyPath)
    let session = ChangeEvent(
      level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory.path, keyPath: nil)
    let user = ChangeEvent(level: SettingsGraphFixture.userLevel, cwd: nil, keyPath: nil)
    var added = userChange
    added.added = [Self.triggerID]
    _ = try await fixture.set(
      .number(Number(Self.mutationTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)
    #expect(try await ChangeEvent.next(of: &first!) == added)
    #expect(try await ChangeEvent.next(of: &second) == added)

    first = nil
    await fixture.store.stopWatching()

    #expect(try await ChangeEvent.next(of: &second) == user)
    #expect(try await ChangeEvent.next(of: &second) == session)
    _ = try await fixture.clear(
      SettingsGraphFixture.triggerKeyPath, level: SettingsGraphFixture.userLevel,
      cwd: fixture.firstDirectory)
    var removed = userChange
    removed.removed = [Self.triggerID]
    #expect(try await ChangeEvent.next(of: &second) == removed)
    try ConfigFileFixture.write(Self.outsideTriggerYAML, in: sessionRoot)
    var outside = session
    outside.changed = [Self.triggerID]
    #expect(try await ChangeEvent.next(of: &second) == outside)
  }

  // MARK: - Load errors

  /// Writes ``sessionTriggerYAML`` to the session file of the first
  /// directory, starts the subscription of that directory, writes `text` to
  /// the file from outside, and reads the event of that write: one event
  /// with no key path for the session level
  /// (``OutsideSettingsWrite/write(_:over:in:expecting:sourceLocation:openChanges:nextChange:)``).
  ///
  /// - Parameters:
  ///   - text: The new text of the file.
  ///   - fixture: The fixture of the test.
  ///   - changed: The dotted key paths that the event must name as changed.
  ///     A text that does not parse changes no value, thus the default is
  ///     none.
  /// - Returns: The iterator of the subscription after the event.
  /// - Throws: What the writes and the subscription throw.
  private static func writeOutside(
    _ text: String, in fixture: SettingsGraphFixture, changed: [String] = []
  ) async throws -> AsyncThrowingStream<String, Error>.AsyncIterator {
    try await OutsideSettingsWrite.write(
      text, over: Self.sessionTriggerYAML, in: try fixture.sessionRoot(of: fixture.firstDirectory),
      expecting: ChangeEvent(
        level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory.path, keyPath: nil,
        changed: changed)
    ) {
      try await fixture.changes(cwd: fixture.firstDirectory)
    } nextChange: { changes in
      try await ChangeEvent.next(of: &changes)
    }
  }

  /// A setting query after a bad outside write gives the last good value, while a
  /// subscription follows the session level.
  @Test func aSettingQueryAfterABadWriteGivesTheLastGoodValue()
    async throws
  {
    let fixture = try SettingsGraphFixture(label: "subscription-bad-value")
    let changes = try await Self.writeOutside(Self.badYAML, in: fixture)

    let reply = try await fixture.setting(
      SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)

    #expect(try reply.object("setting")["value"] as? Double == Self.sessionTrigger)
    withExtendedLifetime(changes) {}
  }

  /// A setting query of a session level that no subscription follows and whose file does not
  /// load gives the coded load problem of the level: the store keeps no copy of such a level
  /// (the user's rule: no cache), and the `problems` query lists the load error.
  @Test func aSettingQueryOfAnUnfollowedBadLevelGivesTheCodedLoadProblem() async throws {
    let fixture = try SettingsGraphFixture(label: "subscription-bad-unfollowed")
    try ConfigFileFixture.write(
      Self.badYAML, in: try fixture.sessionRoot(of: fixture.firstDirectory))

    let reply = try await fixture.setting(
      SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)

    #expect(reply.codes == [SettingsGraphError.levelNotLoadedCode], "\(reply.text)")
  }

  /// The problems query after a bad outside write gives the load error of
  /// the session level, with the file path and the line.
  @Test func theProblemsQueryGivesTheLoadError() async throws {
    let fixture = try SettingsGraphFixture(label: "subscription-bad-problem")
    let file = ConfigCommandFixture.configURL(
      in: try fixture.sessionRoot(of: fixture.firstDirectory))
    // The subscription follows the session level, thus the store keeps its load error.
    let changes = try await Self.writeOutside(Self.badYAML, in: fixture)

    let problems = try await fixture.problems(cwd: fixture.firstDirectory)
    withExtendedLifetime(changes) {}

    let problem = try #require(problems.first, "no problem")
    #expect(problems.count == 1)
    #expect(problem["level"] as? String == SettingsGraphFixture.sessionLevel)
    #expect(problem["cwd"] as? String == fixture.firstDirectory.path)
    #expect(problem["path"] as? String == file.path)
    #expect(problem["line"] as? Int == Self.badYAMLLine)
    #expect(!((problem["message"] as? String) ?? "").isEmpty)
  }

  /// A good outside write after a bad one sends one event that names the
  /// changed key, and the problems query then gives no load error.
  @Test func aGoodWriteClearsTheProblem() async throws {
    let fixture = try SettingsGraphFixture(label: "subscription-bad-clear")
    var changes = try await Self.writeOutside(Self.badYAML, in: fixture)

    try ConfigFileFixture.write(
      Self.outsideTriggerYAML, in: try fixture.sessionRoot(of: fixture.firstDirectory))

    #expect(
      try await ChangeEvent.next(of: &changes)
        == ChangeEvent(
          level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory.path, keyPath: nil,
          changed: [Self.triggerID]))
    #expect(try await fixture.problems(cwd: fixture.firstDirectory).isEmpty)
  }

  // MARK: - The cursor

  /// A client reads the cursor, a change happens, and `changes(after:)`
  /// with that cursor gives the change: its key path is in `added`, and the
  /// event has a cursor after the first one and the time of the change.
  @Test func theChangesAfterACursorGiveTheChange() async throws {
    let fixture = try SettingsGraphFixture(label: "subscription-after")
    let cursor = try await fixture.cursor(cwd: fixture.firstDirectory)
    let before = Date()
    _ = try await fixture.set(
      .number(Number(Self.mutationTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory)

    var changes = try await fixture.changes(cwd: fixture.firstDirectory, after: cursor)

    let change = try await ChangeEvent.nextObject(of: &changes)
    #expect(
      try ChangeEvent(change)
        == ChangeEvent(
          level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory.path,
          keyPath: SettingsGraphFixture.triggerKeyPath, added: [Self.triggerID]))
    let eventCursor = try #require(change["cursor"] as? String)
    #expect(eventCursor != cursor)
    #expect(eventCursor == (try await fixture.cursor(cwd: fixture.firstDirectory)))
    let at = try DateTime(rfc3339: try #require(change["at"] as? String))
    #expect(at >= DateTime(before))
  }

  /// A set of a key that has no value puts its key path in `added`, a set of a
  /// key that has a value puts it in `changed`, and a clear puts it in
  /// `removed`. The test reads each change live before the next write: the
  /// log keeps only the newest change of a key (card ^dcw3jvw), so a replay
  /// of the three gives only the last one.
  @Test func aSetOfAKeyWithAValueIsChangedAndAClearIsRemoved() async throws
  {
    let fixture = try SettingsGraphFixture(label: "subscription-kinds")
    let cursor = try await fixture.cursor(cwd: nil)
    var changes = try await fixture.changes(cwd: nil, after: cursor)
    var events: [ChangeEvent] = []

    for trigger in [Self.mutationTrigger, Self.outsideTrigger] {
      _ = try await fixture.set(
        .number(Number(trigger)), at: SettingsGraphFixture.triggerKeyPath,
        level: SettingsGraphFixture.userLevel, cwd: nil)
      events.append(try await ChangeEvent.next(of: &changes))
    }
    _ = try await fixture.clear(
      SettingsGraphFixture.triggerKeyPath, level: SettingsGraphFixture.userLevel, cwd: nil)
    events.append(try await ChangeEvent.next(of: &changes))

    let user = ChangeEvent(
      level: SettingsGraphFixture.userLevel, cwd: nil, keyPath: SettingsGraphFixture.triggerKeyPath)
    var added = user
    added.added = [Self.triggerID]
    var changed = user
    changed.changed = [Self.triggerID]
    var removed = user
    removed.removed = [Self.triggerID]
    #expect(events == [added, changed, removed])
  }

  /// An outside write of the session file after a read of the cursor is in
  /// the changes after that cursor, also when no subscription followed the
  /// session level at the time of the write.
  @Test func aCursorWithAWorkingDirectoryWatchesItsSessionLevel()
    async throws
  {
    let fixture = try SettingsGraphFixture(label: "subscription-cursor-watch")
    let sessionRoot = try fixture.sessionRoot(of: fixture.firstDirectory)
    try ConfigFileFixture.write(Self.sessionTriggerYAML, in: sessionRoot)
    let cursor = try await fixture.cursor(cwd: fixture.firstDirectory)

    try ConfigFileFixture.write(Self.outsideTriggerYAML, in: sessionRoot)

    try await Self.expectTheSessionTriggerChange(after: cursor, in: fixture)
  }

  /// A read of a setting sees an outside write, and a second outside write
  /// gives the file its first text again. The changes after the cursor still
  /// name the key, because the reader holds the value of the first write.
  @Test func aWriteBackAfterAReadIsInTheChangesAfterTheCursor() async throws {
    let fixture = try SettingsGraphFixture(label: "subscription-cursor-write-back")
    let sessionRoot = try fixture.sessionRoot(of: fixture.firstDirectory)
    try ConfigFileFixture.write(Self.sessionTriggerYAML, in: sessionRoot)
    let cursor = try await fixture.cursor(cwd: fixture.firstDirectory)
    try ConfigFileFixture.write(Self.outsideTriggerYAML, in: sessionRoot)
    _ = try await fixture.setting(
      SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)

    try ConfigFileFixture.write(Self.sessionTriggerYAML, in: sessionRoot)

    try await Self.expectTheSessionTriggerChange(after: cursor, in: fixture)
  }

  /// The ways in which the store stops to watch a session level that it
  /// followed.
  enum WatchEnd: CaseIterable {
    /// The last follower releases the level.
    case release

    /// The store stops each watch.
    case stop
  }

  /// A client reads the cursor while the store follows the session level,
  /// the store stops to watch the level, and the file changes. A new
  /// subscription from the cursor gives the change.
  @Test(arguments: WatchEnd.allCases)
  func aWriteAfterTheEndOfAWatchIsInTheChangesAfterTheCursor(_ end: WatchEnd) async throws {
    let fixture = try SettingsGraphFixture(label: "subscription-cursor-end-\(end)")
    let sessionRoot = try fixture.sessionRoot(of: fixture.firstDirectory)
    try ConfigFileFixture.write(Self.sessionTriggerYAML, in: sessionRoot)
    try await fixture.store.startWatching(cwd: fixture.firstDirectory)
    let cursor = try await fixture.cursor(cwd: fixture.firstDirectory)
    switch end {
    case .release:
      await fixture.store.release(cwd: fixture.firstDirectory)
    case .stop:
      await fixture.store.stopWatching()
    }

    try ConfigFileFixture.write(Self.outsideTriggerYAML, in: sessionRoot)

    try await Self.expectTheSessionTriggerChange(after: cursor, in: fixture)
  }

  /// Subscribes from `cursor` with the first directory, and expects the
  /// outside change of the session trigger as the first event.
  ///
  /// The store logs the change before the subscription starts to read the
  /// log, or never. Thus the call sets a key of the user level after the
  /// start of the subscription: with a lost change, the first event is the
  /// event of that set, and the test fails and does not wait.
  ///
  /// - Parameters:
  ///   - cursor: The cursor to resume after.
  ///   - fixture: The fixture of the test.
  /// - Throws: What the subscription and the set throw.
  private static func expectTheSessionTriggerChange(
    after cursor: String, in fixture: SettingsGraphFixture
  ) async throws {
    var changes = try await fixture.changes(cwd: fixture.firstDirectory, after: cursor)
    _ = try await fixture.set(
      .number(Number(mutationTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(
      try await ChangeEvent.next(of: &changes)
        == ChangeEvent(
          level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory.path, keyPath: nil,
          changed: [triggerID]))
  }

  // MARK: - RESYNC_REQUIRED

  /// A cursor of another store, which is another epoch of the change log,
  /// gives `RESYNC_REQUIRED`, and the subscription then ends.
  @Test func aCursorOfAnotherStoreGivesResyncRequired() async throws {
    let fixture = try SettingsGraphFixture(label: "subscription-epoch")
    let other = try SettingsGraphFixture(label: "subscription-epoch-other")
    let cursor = try await other.cursor(cwd: nil)

    var changes = try await fixture.changes(cwd: nil, after: cursor)

    let text = try #require(
      try await changes.nextWithDeadline("the next element of changes"),
      "the subscription gave no response")
    #expect(try GraphQLReply(text).codes == [GraphQLToolkitError.resyncRequired(reason: "").code])
    #expect(try await changes.nextWithDeadline("the next element of changes") == nil)
  }

  /// The number of the trigger changes of the test of an old cursor: more than one change of
  /// one key, so the log has an older change of the key that it does not give.
  private static let triggerChangeCount = 3

  /// A reader from the oldest cursor gets the newest change of each key that changed, in the
  /// order of the changes, a removed key reads as removed, and the stream gives no
  /// `RESYNC_REQUIRED`: the log keeps the newest change of each key, with no capacity (card
  /// ^dcw3jvw, Extras `KeyedChangeLog`).
  @Test func anOldCursorGetsTheNewestChangeOfEachKey() async throws {
    let fixture = try SettingsGraphFixture(
      label: "subscription-old-cursor", secretStore: InMemorySecretStore([:]))
    let user = SettingsGraphFixture.userLevel
    let cursor = try await fixture.cursor(cwd: nil)
    _ = try await fixture.set(.string("dark"), at: ["theme"], level: user, cwd: nil)
    for change in 0..<Self.triggerChangeCount {
      let trigger = change.isMultiple(of: 2) ? Self.mutationTrigger : Self.outsideTrigger
      _ = try await fixture.set(
        .number(Number(trigger)), at: SettingsGraphFixture.triggerKeyPath, level: user, cwd: nil)
    }
    _ = try await fixture.clear(["theme"], level: user, cwd: nil)

    var changes = try await fixture.changes(cwd: nil, after: cursor)

    let events = [
      try await ChangeEvent.next(of: &changes), try await ChangeEvent.next(of: &changes),
    ]
    #expect(
      events == [
        ChangeEvent(
          level: user, cwd: nil, keyPath: SettingsGraphFixture.triggerKeyPath,
          changed: [Self.triggerID]),
        ChangeEvent(level: user, cwd: nil, keyPath: ["theme"], removed: ["theme"]),
      ])
  }
}

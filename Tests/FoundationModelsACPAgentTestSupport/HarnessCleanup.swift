import FolderWatch
import Foundation
import FoundationModelsACP
import FoundationModelsACPClient
@_spi(Testing) import FoundationModelsACPAgent
import Synchronization
import Testing

// MARK: - The close of each harness of a test (test rule T1)
//
// Test rule T1 (elicitation-plan.md section 10): each test fixture closes
// its sessions also when the test body throws. Each fixture of this target
// wraps one ``AgentClientHarness``. The ``ClosesHarnessesTrait`` keeps each
// harness that a test makes, and closes it when the test body throws. A
// harness closes one time: a second ``close()`` does nothing, so a close in
// the test body and the close of the trait do not collide.

/// The close state of one ``AgentClientHarness``. The harness is a value,
/// so its copies share this one box.
public final class HarnessLifetime: Sendable {
  /// Whether a close started.
  private let closed = Mutex(false)

  /// Makes the state of a harness that is open.
  public init() {}

  /// Whether a close started.
  public var isClosed: Bool {
    closed.withLock { $0 }
  }

  /// Marks the harness as closed.
  ///
  /// - Returns: `true` for the first call, and `false` for each later
  ///   call.
  public func markClosed() -> Bool {
    closed.withLock { closed in
      defer { closed = true }
      return !closed
    }
  }
}

/// The harnesses that one test made, in the order of their make, and the
/// slot of the gate (``HarnessTestGate``) that the test holds while it has
/// harnesses.
public final class HarnessRegistry: Sendable {
  /// The registry of the test that runs now, or `nil` outside a test
  /// with the ``ClosesHarnessesTrait``.
  @TaskLocal public static var current: HarnessRegistry?

  /// The harnesses of the test.
  private let harnesses = Mutex<[AgentClientHarness]>([])

  /// The agents that the test leaves with sessions and no close, which the trait ends after the
  /// test (``endAfterTheTest(_:)``), in the order of their registration.
  private let agentsToEnd = Mutex<[RoutedACPAgent]>([])

  /// The settings stores whose watches the trait ends after the test
  /// (``endAfterTheTest(_:)-(SettingsStore)``).
  private let storesToEnd = Mutex<[SettingsStore]>([])

  /// The directories that the test made (``makeResolvedDirectory(label:)``). At the end of the
  /// test, each watch of a folder in them ends (``waitUntilNoFolderIsWatched()``, card ^6bxzhhx).
  private let directories = Mutex<[URL]>([])

  /// The agents of the test: the agent of each harness, and each agent of
  /// ``endAfterTheTest(_:)``. At the end of the test the trait shuts down each one, before it
  /// waits for the end of the watches of the test (card ^6bxzhhx). Thus the close path of the
  /// product ends the watches, and not the release of an agent.
  ///
  /// A test that waits for the release of its agent hands it back first (``letGo(of:)``): a
  /// reference here keeps the agent until the end of the test (card ^qytf60q).
  private let agentsOfTheTest = Mutex<[RoutedACPAgent]>([])

  /// The actions that end a resource of the test, for example the writer of a named pipe that
  /// the test held, which the trait runs at the end of the test on each path, before it closes a
  /// harness or ends an agent (``runAtTheEndOfTheTest(_:)``).
  private let endActions = Mutex<[@Sendable () -> Void]>([])

  /// The gate that the test takes a slot of when it makes its first
  /// harness.
  private let gate: SlotQueue

  /// Lets one harness factory of the test at a time take the slot, so
  /// two factories that run at the same time take one slot only.
  private let slotTaker = SlotQueue(width: 1)

  /// Whether the test holds a slot of ``gate`` now.
  private let holdsSlot = Mutex(false)

  /// Whether the test waits for the slot of ``gate`` now. The deadline of the body does not count
  /// this wait: a full run queues the tests behind the width of the gate, and a test in the queue
  /// has not started its work.
  private let waitsForSlot = Mutex(false)

  /// Whether the test waits for the slot of the gate now.
  var isWaitingForSlot: Bool { waitsForSlot.withLock { $0 } }

  /// Makes an empty registry that holds no slot.
  ///
  /// - Parameter gate: The gate that the test takes a slot of when it
  ///   makes its first harness.
  init(gate: SlotQueue) {
    self.gate = gate
  }

  /// Takes the slot of the test that runs now, before a factory makes a
  /// harness. Each harness factory of ``AgentClientHarness`` calls it.
  ///
  /// A test with no registry has no ``ClosesHarnessesTrait``, so nothing
  /// can release a slot when the test ends. Such a test takes no slot, and
  /// the call records an issue: the suite must carry the trait.
  static func holdSlotOfCurrentTest() async {
    guard let current else {
      Issue.record(
        "A test that makes a harness needs the .closesHarnesses trait, so it holds a slot of HarnessTestGate."
      )
      return
    }
    await current.holdSlot()
  }

  /// Takes one slot of the gate for the test, when the test holds none.
  /// The first harness of the test takes the slot, and each later harness
  /// uses the same slot. Thus a test never waits for a second slot while
  /// it holds one, and the tests of the gate cannot wait for each other.
  ///
  /// When the task is cancelled before it gets the slot, the test goes on
  /// with no slot: a cancelled test ends soon, and a release then finds no
  /// slot to give back.
  func holdSlot() async {
    waitsForSlot.withLock { $0 = true }
    defer { waitsForSlot.withLock { $0 = false } }
    do {
      try await slotTaker.acquire()
    } catch {
      // Cancelled: the test goes on with no slot.
      return
    }
    defer { slotTaker.release() }
    guard !holdsSlot.withLock({ $0 }) else {
      return
    }
    do {
      try await gate.acquire()
    } catch {
      // Cancelled: the test goes on with no slot.
      return
    }
    holdsSlot.withLock { $0 = true }
  }

  /// Gives back the slot of the test, when the test holds one. The
  /// ``ClosesHarnessesTrait`` calls it when the test ends.
  func releaseSlot() {
    let held = holdsSlot.withLock { holdsSlot in
      defer { holdsSlot = false }
      return holdsSlot
    }
    if held {
      gate.release()
    }
  }

  /// Keeps `harness`, so ``closeAll()`` closes it.
  ///
  /// - Parameter harness: The harness that the test made.
  public func add(_ harness: AgentClientHarness) {
    harnesses.withLock { $0.append(harness) }
    agentsOfTheTest.withLock { $0.append(harness.agent) }
  }

  /// Hands `agent` back: the trait neither shuts it down nor holds it, so the test can wait for
  /// its release. The watches of the agent then end on the paths of its release.
  ///
  /// - Parameter agent: The agent.
  public func letGo(of agent: RoutedACPAgent) {
    let isAgent: (RoutedACPAgent) -> Bool = { $0 === agent }
    agentsOfTheTest.withLock { $0.removeAll(where: isAgent) }
    agentsToEnd.withLock { $0.removeAll(where: isAgent) }
  }

  /// Waits until the folder watcher of the host watches no folder of the test
  /// (``waitUntilUnwatched(_:on:sourceLocation:kept:)``). A watch that never ends fails the test:
  /// a session or a registry of the test did not end.
  func waitUntilNoFolderIsWatched() async {
    await Self.waitUntilUnwatched("the test") { self.watchedFolders() }
  }

  /// Waits until `kept` gives no folder: each watch that a close, a shutdown or a release stopped
  /// has ended.
  ///
  /// A stop does not wait for each watch. A watch of a skills registry whose start is in progress
  /// ends when its start ends, because a start can wait behind the system with no time limit
  /// (Skills `stopWatching()`). A cancelled shutdown waits for none of its stops, and each of them
  /// goes on to its end (``RoutedACPAgent/shutdown()``). So a read of the watched folders directly
  /// after a stop can find a watch that ends a moment later; a test waits for the end here.
  ///
  /// The wait follows the states of the watcher and has the deadline of each wait of a test
  /// (``TestWait/deadline``). A watch that never ends fails the test at the deadline, and the
  /// failure names each folder and its owners (``describe(_:)``).
  ///
  /// The wait can also end with folders still watched and no deadline: the stream of the states
  /// ends (the router of the watcher closed), or something other than the deadline cancels the
  /// task. The call then records the same failure itself, so it never returns in silence with a
  /// folder still watched.
  ///
  /// - Parameters:
  ///   - owner: What the watches belong to, for the failure message.
  ///   - watcher: The watcher of the folders.
  ///   - sourceLocation: The line the failure is reported at.
  ///   - kept: Reads the folders that `watcher` still watches and must not keep.
  public static func waitUntilUnwatched(
    _ owner: String, on watcher: FolderWatcher = HostFolderWatcher.shared,
    sourceLocation: SourceLocation = SourceLocation(
      fileID: #fileID, filePath: #filePath, line: #line, column: #column),
    kept: @escaping @Sendable () -> [URL]
  ) async {
    guard !kept().isEmpty else {
      return
    }
    let condition = "the end of each folder watch of \(owner)"
    // `seen` runs only at the deadline, before the guard records its failure and cancels the wait.
    let deadlineRecorded = Mutex(false)
    await TestWait.guarding(
      condition,
      seen: {
        deadlineRecorded.withLock { $0 = true }
        return "still watched: \(describe(kept()))"
      },
      sourceLocation: sourceLocation
    ) {
      for await _ in watcher.stateChanges() where kept().isEmpty {
        return
      }
    }
    let still = kept()
    guard !still.isEmpty, !deadlineRecorded.withLock({ $0 }) else {
      return
    }
    Issue.record(
      Comment(
        rawValue: "the wait for \(condition) ended before its deadline with folders still watched "
          + "(the stream of the watcher states ended, or the task was cancelled): \(describe(still))"),
      sourceLocation: sourceLocation)
  }

  /// Lets go of the harness of `lifetime`. A harness that closed needs no
  /// close of the trait. The registry still holds the agent of the harness;
  /// a test that waits for the release of the agent hands it back
  /// (``letGo(of:)``).
  ///
  /// - Parameter lifetime: The close state of the harness.
  public func remove(_ lifetime: HarnessLifetime) {
    harnesses.withLock { harnesses in
      harnesses.removeAll { $0.lifetime === lifetime }
    }
  }

  /// Keeps `agent`, so that the trait ends it after the test with its own shutdown
  /// (`RoutedACPAgent.shutdown()`, the path of a real host at the end of the process): each of
  /// its sessions closes, and each folder watch of the sessions stops (card ^z45pcx5).
  ///
  /// A fixture calls it for an agent that it leaves with sessions and no close, for example an
  /// agent with no connection, or the first agent of a simulated kill, which the test still reads
  /// after it made the second agent. The end comes after the test body, so a read of the agent or
  /// of its folders in the test comes first.
  ///
  /// - Parameter agent: The agent.
  public func endAfterTheTest(_ agent: RoutedACPAgent) {
    agentsToEnd.withLock { $0.append(agent) }
    agentsOfTheTest.withLock { $0.append(agent) }
  }

  /// Keeps `store`, so that the trait ends its watches after the test
  /// (`SettingsStore.endWatching()`).
  ///
  /// A fixture calls it for a store that no agent owns. Such a store stops its watches only at
  /// its release, and the check of the watched folders after the test can come first.
  ///
  /// - Parameter store: The store.
  public func endAfterTheTest(_ store: SettingsStore) {
    storesToEnd.withLock { $0.append(store) }
  }

  /// Ends the watches of each store of ``endAfterTheTest(_:)-(SettingsStore)``, and lets go of
  /// the stores.
  func endStores() async {
    let stores = storesToEnd.withLock { stores in
      defer { stores.removeAll() }
      return stores
    }
    for store in stores {
      await store.endWatching()
    }
  }

  /// The agents of a list, each one time, in the order of their first place in the list.
  ///
  /// - Parameter agents: The agents.
  /// - Returns: The agents with no repeat.
  private static func distinct(_ agents: [RoutedACPAgent]) -> [RoutedACPAgent] {
    var seen = Set<ObjectIdentifier>()
    return agents.filter { seen.insert(ObjectIdentifier($0)).inserted }
  }

  /// Keeps `directory` as a directory of the test (``makeResolvedDirectory(label:)``).
  ///
  /// - Parameter directory: The directory.
  public func addDirectory(_ directory: URL) {
    directories.withLock { $0.append(directory.standardizedFileURL) }
  }

  /// The folders in a directory of the test that the folder watcher of the host
  /// (``HostFolderWatcher/shared``) watches now.
  ///
  /// - Returns: The folders, in the order of their paths.
  func watchedFolders() -> [URL] {
    Self.watchedFolders(under: directories.withLock { $0 })
  }

  /// The folders that the folder watcher of the host watches below some directories, the
  /// directories included. This is the one prefix match of the watched folders.
  ///
  /// - Parameter directories: The directories.
  /// - Returns: The folders, in the order of their paths.
  public static func watchedFolders(under directories: [URL]) -> [URL] {
    let roots = directories.map { $0.canonicalPath + "/" }
    return HostFolderWatcher.shared.states.keys.filter { folder in
      let path = folder.canonicalPath + "/"
      return roots.contains { path.hasPrefix($0) }
    }.sorted { $0.path < $1.path }
  }

  /// The folders in a directory of the test that runs now that the folder watcher of the host
  /// watches (``watchedFolders()``). A test that proves the end of its watches gives it to
  /// ``waitUntilUnwatched(_:on:sourceLocation:kept:)``.
  ///
  /// - Returns: The folders, in the order of their paths, or no folder for a test with no
  ///   registry.
  public static func watchedFoldersOfTheCurrentTest() -> [URL] {
    current?.watchedFolders() ?? []
  }

  /// Names each folder with the owners of its live watches (``HostWatchOwners``), or with
  /// `package` when no watch of the agent package watches it: then a package that watches through
  /// its own code holds it.
  ///
  /// - Parameter folders: The watched folders.
  /// - Returns: The text, one folder after the other.
  public static func describe(_ folders: [URL]) -> String {
    folders.map { folder in
      let owners = HostWatchOwners.owners(of: folder)
      return "\(folder.path) [\(owners.isEmpty ? "package" : owners.joined(separator: ", "))]"
    }.joined(separator: ", ")
  }

  /// Keeps `action`, so that the trait runs it at the end of the test, on each path: when the
  /// body returns, when it throws, and after a failed expectation (card ^waw3sd1). The actions
  /// run before the close of a harness and the end of an agent, so a child process of a session
  /// that waits on a resource of the test ends first.
  ///
  /// - Parameter action: The action. It must not wait for the agent.
  public func runAtTheEndOfTheTest(_ action: @escaping @Sendable () -> Void) {
    endActions.withLock { $0.append(action) }
  }

  /// Runs each action of ``runAtTheEndOfTheTest(_:)``, the last one first, and lets go of them.
  func runEndActions() {
    let actions = endActions.withLock { actions in
      defer { actions.removeAll() }
      return actions
    }
    for action in actions.reversed() {
      action()
    }
  }

  /// Keeps `action` for the end of the test that runs now (``runAtTheEndOfTheTest(_:)``). A test
  /// with no registry has no ``ClosesHarnessesTrait``, so nothing can run the action; the call
  /// records an issue: the suite must carry the trait.
  ///
  /// - Parameter action: The action.
  public static func runAtTheEndOfTheCurrentTest(_ action: @escaping @Sendable () -> Void) {
    guard let registry = current else {
      Issue.record(
        "A fixture leaves a resource to end at the end of the test, and the suite has no .closesHarnesses trait.")
      return
    }
    registry.runAtTheEndOfTheTest(action)
  }

  /// Ends each agent of ``endAfterTheTest(_:)``, the last one first, and lets go of them. Then
  /// it shuts down each other agent of the test: the agent of each harness.
  /// The shutdown is the close path of the product (`RoutedACPAgent.shutdown()`): it stops each
  /// folder watch of the agent. The process has one folder watcher, so an agent that a test left
  /// running kept its watches on it, and the check of the watched folders after the test found
  /// them (card ^qytf60q).
  func endAgents() async {
    let agents = agentsToEnd.withLock { agents in
      defer { agents.removeAll() }
      return agents
    }
    for agent in Self.distinct(agents.reversed() + agentsOfTheTest.withLock { $0 }) {
      await agent.shutdown()
    }
  }

  /// Keeps `agent` for the end after the test that runs now (``endAfterTheTest(_:)``). A test
  /// with no registry has no ``ClosesHarnessesTrait``, so nothing can end the agent; the call
  /// records an issue: the suite must carry the trait.
  ///
  /// - Parameter agent: The agent.
  public static func endAfterTheCurrentTest(_ agent: RoutedACPAgent) {
    guard let registry = current else {
      Issue.record("A fixture leaves an agent to end after the test, and the suite has no .closesHarnesses trait.")
      return
    }
    registry.endAfterTheTest(agent)
  }

  /// The limit of the dump of ``describeState()``: a part of the state that is not read after this
  /// time is named as not read.
  ///
  /// SOURCE: a read of the state waits on the actor of a session. A session that hangs can hold
  /// its actor, so the read needs a limit. A read of a free actor takes microseconds; 5 s is the
  /// room of a loaded machine.
  static let dumpLimit = Duration.seconds(5)

  /// A text that names the state of each harness of the test: for each, what the client saw last
  /// (the last updates), and the state of each session of its agent (the ledger, the queued mail,
  /// the open questions). A test whose body does not end prints it, so one failure says which run
  /// never settled and why.
  ///
  /// - Returns: The text. A part that could not be read in ``dumpLimit`` says so.
  public func describeState() async -> String {
    let harnesses = self.harnesses.withLock { $0 }
    if harnesses.isEmpty { return "the test made no harness yet" }
    let parts = Mutex<[Int: String]>([:])
    let done = Mutex(0)
    let reading = Task {
      await withTaskGroup(of: Void.self) { group in
        for (index, harness) in harnesses.enumerated() {
          group.addTask {
            let seen = await harness.collector?.updates ?? []
            let lead = await harness.agent.stateLead()
            let clientLead = await Self.clientLead(of: harness, updates: seen)
            let details = await harness.agent.stateDetails()
            let text = "harness \(index)\nLEAD\n" + lead + "\n" + clientLead + "\nDETAILS\n"
              + UpdateCollector.summary(of: seen) + "\n" + details
            parts.withLock { $0[index] = text }
            done.withLock { $0 += 1 }
          }
        }
      }
    }
    let waitEnded = AsyncStream<Void>.makeStream()
    let timer = Task {
      try? await Task.sleep(for: Self.dumpLimit)
      waitEnded.continuation.yield()
      waitEnded.continuation.finish()
    }
    let finished = Task {
      await reading.value
      waitEnded.continuation.yield()
      waitEnded.continuation.finish()
    }
    for await _ in waitEnded.stream { break }
    timer.cancel()
    finished.cancel()
    let read = parts.withLock { $0 }
    return harnesses.indices.map { index in
      read[index] ?? "harness \(index): not read in \(Self.dumpLimit): its agent or its collector holds its actor"
    }.joined(separator: "\n")
  }

  /// The number of the last updates that the lead of a state dump names.
  static let leadUpdateCount = 5

  /// The lead lines of the client side of one harness in a state dump: the open questions with
  /// their text, and the last updates that the client saw.
  ///
  /// - Parameters:
  ///   - harness: The harness.
  ///   - updates: The updates that its collector holds.
  /// - Returns: The lines.
  static func clientLead(of harness: AgentClientHarness, updates: [UpdateSessionNotification]) async -> String {
    let questions = await MainActor.run {
      harness.client.openSessions.flatMap { session in
        session.pendingElicitations.map { "\"\($0.request.message)\" (\(session.sessionId.rawValue))" }
      }
    }
    let last = updates.suffix(leadUpdateCount).map { notification in
      "  " + String(String(describing: notification.update).prefix(200))
    }
    return "open questions at the client: \(questions.count) \(questions)\nthe last \(last.count) update(s) the client saw:\n"
      + last.joined(separator: "\n")
  }

  /// Lets go of each kept harness. The tasks of an agent keep the task
  /// local of the test, and with it this registry. Thus the registry must
  /// not keep a harness, and its agent and models, after the test.
  public func removeAll() {
    harnesses.withLock { $0.removeAll() }
    agentsOfTheTest.withLock { $0.removeAll() }
  }

  /// Closes each kept harness, in the reverse order of their make, and
  /// then lets go of them.
  public func closeAll() async {
    for harness in harnesses.withLock({ $0 }).reversed() {
      await harness.close()
    }
    removeAll()
  }
}

/// The trait that closes each harness of each test of a suite when the
/// test body throws (test rule T1).
///
/// Give it to a suite with `@Suite(.closesHarnesses)`. It applies to each
/// test of the suite, and to each case of a parameterized test. A test that
/// makes a harness also holds a slot of the gate (``HarnessTestGate``) from
/// its first harness until it ends, so not too many tests with harnesses
/// hold file descriptors at the same time.
public struct ClosesHarnessesTrait: SuiteTrait, TestTrait, TestScoping {
  /// The trait applies to each test of the suite.
  public var isRecursive: Bool { true }

  /// The gate that a test takes a slot of when it makes its first harness.
  private let gate: SlotQueue

  /// How long the body of a test can run, counted from its start. The time that the test waits for
  /// the slot of the gate does not count.
  private let deadline: Duration

  /// Makes the trait.
  ///
  /// - Parameters:
  ///   - gate: The gate that a test takes a slot of when it makes its first harness.
  ///   - deadline: The longest time that the body can run. The default is ``TestWait/limit``: a
  ///     body is a number of waits, each of which has that limit, and a body that is not done
  ///     after one limit waits on a product call that does not return.
  public init(gate: SlotQueue = HarnessTestGate.shared, deadline: Duration = TestWait.limit) {
    self.gate = gate
    self.deadline = deadline
  }

  /// Gives a scope to each test case only, and not to the suite: a
  /// harness belongs to the one test that made it.
  public func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
    testCase == nil ? nil : self
  }

  /// Runs the test in the scope of ``run(_:)``.
  public func provideScope(
    for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void
  ) async throws {
    try await run(function)
  }

  /// Runs `function` with a new ``HarnessRegistry``. When it throws,
  /// it closes each harness that it made, and then the error goes
  /// on. After it, also when it throws, it ends each agent that a
  /// fixture left to it (``HarnessRegistry/endAfterTheTest(_:)``), and
  /// shuts down the agent of each harness (``HarnessRegistry/endAgents()``),
  /// but not an agent that the test handed back
  /// (``HarnessRegistry/letGo(of:)``). Before
  /// that, on each path, it runs each end action of the test
  /// (``HarnessRegistry/runAtTheEndOfTheTest(_:)``). At the end, it releases
  /// the slot of the gate that the first harness took, also when it throws.
  ///
  /// A watch counts the time of the body from its start, without the wait for the gate. When the
  /// body is not done after the deadline, the watch records an issue with the name of the test
  /// and the state of its harnesses, runs the end actions, closes the harnesses and ends the
  /// agents. The close path of the product then ends the waits of a hung body.
  ///
  /// A test that returns closes its own harnesses. Some tests keep a run
  /// open on purpose until the test ends, and a close of such a harness
  /// waits for that run. Thus the scope does not close after a function that
  /// returns.
  ///
  /// The child process of an exit test has no test, so it calls this to
  /// make harnesses.
  ///
  /// - Parameter function: The work.
  /// - Throws: What `function` throws.
  public func run(_ function: @Sendable () async throws -> Void) async throws {
    let registry = HarnessRegistry(gate: gate)
    defer { registry.releaseSlot() }
    let watch = Self.watchDeadline(of: registry, deadline: deadline)
    defer { watch.cancel() }
    do {
      try await HarnessRegistry.$current.withValue(registry) {
        try await function()
      }
    } catch {
      registry.runEndActions()
      await registry.closeAll()
      await registry.endAgents()
      await registry.endStores()
      throw error
    }
    registry.runEndActions()
    await registry.endAgents()
    await registry.endStores()
    // The body and the end of its agents are done. The wait for the watches has its own deadline.
    watch.cancel()
    await registry.waitUntilNoFolderIsWatched()
    registry.removeAll()
  }
}

extension ClosesHarnessesTrait {
  /// Starts the watch of the deadline of a test body. The deadline counts only the time in which
  /// the test does not wait for the slot of the gate: when the timer runs out while the test
  /// waits for the slot, it starts again.
  ///
  /// On the deadline the watch records an issue with the name of the test and the state of its
  /// harnesses (``HarnessRegistry/describeState()``). Then it runs the end actions of the test,
  /// closes its harnesses and ends its agents: the close path of the product ends the prompts
  /// and the waits of a hung body, so the body ends with an error and the test ends. The body
  /// has no copy in the watch, because the closure of the scope cannot escape.
  ///
  /// - Parameters:
  ///   - registry: The registry of the test.
  ///   - deadline: The longest time of the body.
  /// - Returns: The watch. Cancel it when the body ends.
  fileprivate static func watchDeadline(of registry: HarnessRegistry, deadline: Duration) -> Task<
    Void, Never
  > {
    let name = Test.current?.name ?? "a test"
    return Task {
      while true {
        do {
          try await Task.sleep(for: deadline)
        } catch {
          return
        }
        if registry.isWaitingForSlot { continue }
        let state = await registry.describeState()
        let head = "The body of \(name) did not end in \(deadline), counted without the wait for the gate."
        let cause = "It waits on a product call that does not return. State of its harnesses:"
        Issue.record(Comment(rawValue: "\(head) \(cause)\n\(state)"))
        registry.runEndActions()
        await registry.closeAll()
        await registry.endAgents()
        return
      }
    }
  }
}

extension Trait where Self == ClosesHarnessesTrait {
  /// Closes each harness of each test when the test body throws (test
  /// rule T1).
  public static var closesHarnesses: Self { Self() }
}

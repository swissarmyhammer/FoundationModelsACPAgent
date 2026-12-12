import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// A source of the hardware id with a fixed text, so that no test reads the
/// hardware id of the computer that runs it.
struct FixedHardwareID: HardwareIDSource {
  /// The text that the source gives, or `nil` for a source that refuses the
  /// read.
  let text: String?

  /// Gives ``text``.
  ///
  /// - Returns: The fixed text, or `nil`.
  func hardwareID() -> String? {
    text
  }
}

/// A clock of the scheduler that only the test moves.
///
/// Each wait of the scheduler stays until ``advance(to:)`` moves the time to
/// its deadline or later. ``sleeps`` gives the deadline of each wait when it
/// starts: the event that the scheduler waits now.
final class ManualScheduleClock: AgentScheduleClock {
  /// One wait of the scheduler.
  private struct Sleeper {
    /// The time that ends the wait.
    let deadline: Date

    /// The continuation of the wait.
    let continuation: CheckedContinuation<Void, any Error>
  }

  /// The time of the clock and the open waits.
  private struct State {
    /// The current time.
    var now: Date

    /// The open waits, by a key of their own.
    var sleepers: [UUID: Sleeper] = [:]
  }

  /// The time of the clock and the open waits.
  private let state: Mutex<State>

  /// The deadline of each wait, when the wait starts.
  let sleeps: AsyncStream<Date>

  /// The input of ``sleeps``.
  private let sleepStarts: AsyncStream<Date>.Continuation

  /// Makes a clock at `start`.
  ///
  /// - Parameter start: The first time of the clock.
  init(start: Date) {
    state = Mutex(State(now: start))
    (sleeps, sleepStarts) = AsyncStream.makeStream(of: Date.self)
  }

  /// The current time.
  var now: Date {
    state.withLock { $0.now }
  }

  /// Waits until ``advance(to:)`` moves the time to `deadline` or later.
  ///
  /// - Parameter deadline: The time to wake.
  /// - Throws: `CancellationError` when the task is cancelled.
  func sleep(until deadline: Date) async throws {
    let key = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let isDue = state.withLock { state -> Bool in
          guard deadline > state.now, !Task.isCancelled else { return true }
          state.sleepers[key] = Sleeper(deadline: deadline, continuation: continuation)
          return false
        }
        if isDue {
          continuation.resume()
        } else {
          sleepStarts.yield(deadline)
        }
      }
    } onCancel: {
      let sleeper = state.withLock { $0.sleepers.removeValue(forKey: key) }
      sleeper?.continuation.resume(throwing: CancellationError())
    }
  }

  /// Moves the time to `time`, and ends each wait whose deadline is not
  /// later.
  ///
  /// - Parameter time: The new time.
  func advance(to time: Date) {
    let due = state.withLock { state -> [Sleeper] in
      state.now = time
      let keys = state.sleepers.filter { $0.value.deadline <= time }.map(\.key)
      return keys.compactMap { state.sleepers.removeValue(forKey: $0) }
    }
    for sleeper in due {
      sleeper.continuation.resume()
    }
  }
}

/// The schedule files and the parts that the schedule suites share.
enum ScheduleTestFiles {
  /// The hardware id of the Mac of each test. It is not the hardware id of
  /// the computer that runs the test.
  static let hardwareID = "6F0C5C3A-8E1D-4B7A-9C2E-1D2F3A4B5C6D"

  /// The id of another Mac.
  static let otherMachine = "0000000000000000"

  /// The display name of the Mac of each test. It is not the computer name of
  /// the computer that runs the test.
  static let machineName = "Schedule Test Mac"

  /// The first time of the clock of each test.
  static let start = Date(timeIntervalSince1970: 1_900_000_000)

  /// The time between ``start`` and the one firing of each schedule.
  static let lead: TimeInterval = 3600

  /// The prompt of each schedule.
  static let prompt = "Write the report of the schedule."

  /// The fence line that opens and closes a frontmatter block.
  private static let fence = "---"

  /// The format of the one time of a schedule: ISO 8601 in UTC.
  private static let timeFormat = Date.ISO8601FormatStyle()

  /// The id of the Mac of each test.
  static var machine: String {
    MachineID.id(hardwareID: hardwareID)
  }

  /// The time of the one firing of each schedule.
  static var fireTime: Date {
    start.addingTimeInterval(lead)
  }

  /// Writes `<layerRoot>/schedules/<id>/SCHEDULE.md`: a schedule that fires
  /// one time at ``fireTime``.
  ///
  /// - Parameters:
  ///   - id: The id of the schedule.
  ///   - layerRoot: The root of the layer.
  ///   - machine: The `machine` key.
  ///   - folder: The `folder` key, or `nil` for none.
  /// - Throws: The error of the file system.
  static func write(
    id: String, in layerRoot: URL, machine: String = ScheduleTestFiles.machine, folder: URL? = nil
  ) throws {
    var lines = [
      "schedule: \"\(timeFormat.format(fireTime))\"",
      "machine: \"\(machine)\"",
    ]
    if let folder {
      lines.append("folder: \"\(folder.path)\"")
    }
    let file = layerRoot.appendingPathComponent("schedules/\(id)/SCHEDULE.md")
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let text = ([fence] + lines + [fence]).joined(separator: "\n") + "\n" + prompt + "\n"
    try text.write(to: file, atomically: true, encoding: .utf8)
  }

  /// Loads the schedule `id` from one layer.
  ///
  /// - Parameters:
  ///   - id: The id of the schedule.
  ///   - layer: The layer that holds it.
  /// - Returns: The schedule.
  /// - Throws: The error of the load, or a failed `#require` when the
  ///   schedule did not load.
  static func definition(_ id: String, in layer: DotfolderStack.Layer) async throws
    -> ScheduleDefinition?
  {
    let registry = AgentRegistry(layers: [layer], watchService: nil)
    try await registry.load()
    return registry.scheduleCatalog().definition(named: id)
  }

  /// Loads the default agent of a new user layer whose root `AGENT.md` is
  /// the default agent.
  ///
  /// - Parameter label: The label of the layer folder.
  /// - Returns: The default agent.
  /// - Throws: The error of the write or the load, or a failed `#require`
  ///   when the default agent did not load.
  static func defaultAgent(label: String) async throws -> AgentDefinition {
    let root = makeResolvedDirectory(label: "\(label)-agent-layer")
    try AgentFolderFixture.writeAgent(named: AgentCatalog.defaultAgentID, in: root)
    let registry = AgentRegistry(
      layers: [DotfolderStack.Layer(source: .user, root: root)], watchService: nil)
    try await registry.load()
    return try #require(registry.catalog().defaultAgent)
  }

  /// Gives a path under a file, thus no folder can be made at the path.
  ///
  /// - Returns: The path.
  /// - Throws: The error of the write of the file.
  static func blockedFolder() throws -> URL {
    let blocker = makeResolvedDirectory(label: "ScheduleTestFiles-blocker")
      .appendingPathComponent("file")
    try Data().write(to: blocker)
    return blocker.appendingPathComponent("folders", isDirectory: true)
  }

  /// Makes the settings folders of a test over a new throwaway home.
  ///
  /// - Parameter label: The label of the folders.
  /// - Returns: The settings folders.
  /// - Throws: The error of the dotfolder name.
  static func settingsFolders(label: String) throws -> SettingsFolders {
    SettingsFolders(
      name: try DotfolderName("schedule-test"), home: AgentHomeFixture.make(label: label),
      environment: [:])
  }

  /// Makes an in-memory session directory that starts sessions of the
  /// default agent.
  ///
  /// - Parameter label: The label of the default folder.
  /// - Returns: The directory.
  static func directory(label: String) -> InMemorySessionDirectory {
    InMemorySessionDirectory(
      launcher: InMemorySessionDirectory.Launcher(
        agentIDs: [AgentCatalog.defaultAgentID],
        defaultWorkingDirectory: makeResolvedDirectory(label: "\(label)-default")))
  }

  /// Gives the reader of the last reply of a session of an in-memory
  /// directory: the in-memory directory keeps no reply text, thus its last
  /// summary stands in.
  ///
  /// - Parameter directory: The directory.
  /// - Returns: The reader.
  static func lastReply(
    in directory: InMemorySessionDirectory
  ) -> DirectoryScheduleSessionHost.LastReplyReader {
    { try await directory.summary(of: $0)?.lastSummary }
  }

  /// Gives the run of a start.
  ///
  /// - Parameter start: The start of a firing.
  /// - Returns: The run, or `nil` for a failed start.
  static func run(of start: ScheduleFiringStart) -> ScheduleFiringRun? {
    if case .started(let run) = start {
      return run
    }
    return nil
  }

  /// Gives the reason of a failed start.
  ///
  /// - Parameter start: The start of a firing.
  /// - Returns: The reason, or `nil` for a start that started a run.
  static func failure(of start: ScheduleFiringStart) -> String? {
    if case .failed(let reason) = start {
      return reason
    }
    return nil
  }
}

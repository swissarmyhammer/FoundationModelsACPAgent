import Foundation
import FoundationModelsAgents
import FoundationModelsExtras
import SystemConfiguration

/// The seams of the schedules of the process: the source of the hardware id,
/// the clock of the scheduler and the display name of this Mac. A test gives a
/// fixed hardware id, a clock that the test moves and a fixed name.
public struct ScheduleSeams: Sendable {
  /// The source of the hardware id of this Mac.
  public var hardwareID: any HardwareIDSource

  /// The clock of the scheduler.
  public var clock: any AgentScheduleClock

  /// The display name of this Mac: the name that the scheduler writes into
  /// the machines file of the user layer, and that the `schedules` endpoint
  /// shows. It is never the id of the Mac.
  public var machineName: String

  /// The seams of the product: the `IOPlatformUUID` of this Mac, the clock
  /// of the system and the computer name. Each access reads the computer
  /// name again (``ProcessSchedules/computerName()``), thus a rename of the
  /// computer goes into the next seams.
  public static var live: ScheduleSeams {
    ScheduleSeams(
      hardwareID: IOPlatformUUIDSource(), clock: SystemScheduleClock(),
      machineName: ProcessSchedules.computerName())
  }

  /// Makes the seams.
  ///
  /// - Parameters:
  ///   - hardwareID: The source of the hardware id of this Mac.
  ///   - clock: The clock of the scheduler.
  ///   - machineName: The display name of this Mac.
  public init(hardwareID: any HardwareIDSource, clock: any AgentScheduleClock, machineName: String) {
    self.hardwareID = hardwareID
    self.clock = clock
    self.machineName = machineName
  }
}

/// The one scheduler of the process (card ^6vsef6f): one `ScheduleRunner`
/// of FoundationModelsAgents over the schedules of the user layer, with the
/// id of this Mac, the record store of this Mac and the shared
/// `ScheduleSessionStarter` of FoundationModelsAgents over the session host
/// of the agent (``DirectoryScheduleSessionHost``, cards ^mjb8t4v, ^7d5gpam).
///
/// ``make(settingsFolders:directory:lastReply:seams:)`` makes the parts and
/// reads no file. ``start()`` loads the registry and then starts the runner, as the
/// runner asks. ``stop()`` stops the runner and the watch of the registry.
///
/// The registry has the layers of the agents stack below the project layer:
/// the defaults layer and the user layer. A schedule of a project layer does
/// not fire here yet: `ScheduleRunner` reads one registry, and a registry
/// has a fixed list of layers, thus the open project layers need an API of
/// FoundationModelsAgents first.
struct ProcessSchedules: Sendable {
  /// The folder of the schedule state in the local root of the home.
  static let folderName = "schedules"

  /// The folder of the record files in ``folderName``.
  static let recordsFolderName = "records"

  /// The folder of the empty folders of the user schedules in
  /// ``folderName``.
  static let emptyFoldersFolderName = "folders"

  /// The registry of the schedules.
  let registry: AgentRegistry

  /// The runner of the schedules.
  let runner: ScheduleRunner

  /// The `schedules` endpoint over ``runner``, or `nil` when its schema does
  /// not build (the log tells why). Each session gives its group to its one
  /// GraphQL endpoint `sah` (card ^hc9q8th).
  let graph: SchedulesGraph?

  /// Gives the folder of the record files: `<local>/schedules/records/`.
  ///
  /// - Parameter home: The home of the host.
  /// - Returns: The folder.
  static func recordsFolder(in home: AgentHome) -> URL {
    stateFolder(in: home).appendingPathComponent(recordsFolderName, isDirectory: true)
  }

  /// Gives the folder of the empty folders of the user schedules:
  /// `<local>/schedules/folders/`.
  ///
  /// - Parameter home: The home of the host.
  /// - Returns: The folder.
  static func emptyFoldersFolder(in home: AgentHome) -> URL {
    stateFolder(in: home).appendingPathComponent(emptyFoldersFolderName, isDirectory: true)
  }

  /// Gives the folder of the schedule state of this Mac: `<local>/schedules/`.
  ///
  /// - Parameter home: The home of the host.
  /// - Returns: The folder.
  private static func stateFolder(in home: AgentHome) -> URL {
    home.local.appendingPathComponent(folderName, isDirectory: true)
  }

  /// Makes the scheduler of the process. It reads no file.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the host: the agents stack
  ///     gives the layers, and the home gives the local root.
  ///   - directory: The session directory that opens the session of each
  ///     firing and sends each `notify` mail.
  ///   - lastReply: Reads the full last reply of a session: the result of
  ///     each run.
  ///   - watchService: The dotfolder watch service of the host, through
  ///     which the agents registry follows the changes of the schedule
  ///     files, or `nil` for no watch.
  ///   - conflictVersions: The conflict source of the agents registry of the
  ///     scheduler: the source of the host
  ///     (``RoutedACPAgent/agentConflictVersions``), so a host that gives a
  ///     source with no file presenter gets no presenter from the scheduler
  ///     either (card ^bzk6xe7).
  ///   - seams: The source of the hardware id, the clock and the display
  ///     name of this Mac.
  /// - Returns: The scheduler, or `nil` when this Mac has no id. Then no
  ///   schedule fires on this Mac, and the log tells why.
  static func make(
    settingsFolders: SettingsFolders, directory: any SessionDirectory,
    lastReply: @escaping DirectoryScheduleSessionHost.LastReplyReader,
    watchService: DotfolderWatchService?, conflictVersions: any AgentConflictVersionSource,
    seams: ScheduleSeams
  ) -> ProcessSchedules? {
    let machine: String
    switch MachineID.read(from: seams.hardwareID) {
    case .identified(let id):
      machine = id
    case .unavailable(let reason):
      ACPAgentTelemetry.logger(.schedules).error("\(reason)")
      return nil
    }
    let home = settingsFolders.home
    let registry = AgentRegistry(
      layers: userLayers(of: settingsFolders), watchService: watchService,
      conflictVersions: conflictVersions)
    let machineName = seams.machineName
    let runner = ScheduleRunner(
      registry: registry, machine: machine, machineName: machineName,
      store: ScheduleRecordFileStore(folder: recordsFolder(in: home)),
      starter: ScheduleSessionStarter(
        registry: registry,
        host: DirectoryScheduleSessionHost(
          directory: directory, emptyFoldersRoot: emptyFoldersFolder(in: home),
          lastReply: lastReply)),
      clock: seams.clock)
    let graph: SchedulesGraph?
    do {
      graph = try SchedulesGraph(runner: runner, machineName: machineName)
    } catch {
      ACPAgentTelemetry.logger(.schedules).error(
        "The schedules endpoint did not build: \(error.localizedDescription)")
      graph = nil
    }
    return ProcessSchedules(registry: registry, runner: runner, graph: graph)
  }

  /// The display name of this Mac for the texts of the `schedules` endpoint:
  /// the computer name of the system settings, else the host name. A text of
  /// the endpoint never holds the id of a Mac (FoundationModelsAgents
  /// `SchedulesToolContext.machineName`).
  ///
  /// - Returns: The name.
  static func computerName() -> String {
    SCDynamicStoreCopyComputerName(nil, nil).map { $0 as String }
      ?? ProcessInfo.processInfo.hostName
  }

  /// Gives the layers of the agents stack below the project layer.
  ///
  /// The stack needs a working folder for its project layer, and this list
  /// drops that layer. Thus the local root of the home stands in as the
  /// working folder, and no layer of it is kept.
  ///
  /// - Parameter settingsFolders: The settings folders of the host.
  /// - Returns: The layers, lowest precedence first.
  static func userLayers(of settingsFolders: SettingsFolders) -> [DotfolderStack.Layer] {
    settingsFolders.stack(for: .agents, workingDirectory: settingsFolders.home.local).layers
      .filter { $0.source != .project }
  }

  /// Loads the registry, and then starts the runner. A failure is logged,
  /// and then no schedule fires in this process.
  func start() async {
    do {
      try await registry.load()
      try await runner.start()
    } catch {
      ACPAgentTelemetry.logger(.schedules).error(
        "The scheduler of the process did not start. No schedule fires in this process.",
        metadata: [
          ACPAgentTelemetry.LogMetadataKey.errorType:
            "\(ACPAgentTelemetry.errorTypeName(of: error))"
        ])
    }
  }

  /// Stops the runner and the watch of the registry.
  func stop() async {
    await runner.stop()
    await registry.stopWatching()
  }
}

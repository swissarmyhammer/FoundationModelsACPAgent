import Foundation
import FoundationModelsRouter
import Synchronization

/// The recording roots of the projects of the project store of the home.
///
/// Each root comes from the settings of its project
/// (``LoadedSessionContext/load(workingDirectory:from:)``), thus it is the
/// root that `session/new` records the sessions of that project under. Two
/// clients walk the project store with this one resolution:
/// Empty Trash searches the roots for the folders of the deleted sessions
/// and for the sessions that are left, and ``SnapshotInventory`` lists the session folders of
/// each root to find the recorded session keys.
struct RegisteredRecordingRoots: Sendable {
  /// A recording root that the resolution cannot give.
  enum Failure: Sendable {
    /// The project store cannot be read. The resolution gives no root.
    case registryUnreadable(any Error)

    /// The settings of one registered project cannot be read. The
    /// resolution gives no root for that project.
    case projectUnreadable(project: URL, error: any Error)

    /// The error that the resolution met.
    var error: any Error {
      switch self {
      case .registryUnreadable(let error), .projectUnreadable(_, let error):
        return error
      }
    }

    /// The fixed message of the log record of this failure. It holds no path, because a path can
    /// hold content.
    var logMessage: String {
      switch self {
      case .registryUnreadable:
        return "The project store cannot be read. No registered project gives a recording root."
      case .projectUnreadable:
        return
          "The settings of a registered project cannot be read. That project gives no recording root."
      }
    }

    /// Writes one `warning` record: the fixed message and the type of the error.
    func log() {
      ACPAgentTelemetry.logger(.transcripts).warning(
        "\(logMessage)", metadata: ACPAgentTelemetry.errorMetadata(error))
    }
  }

  /// The resolved recording roots, one for each registered project whose
  /// settings can be read, in the order of the project store.
  let roots: [URL]

  /// Each root that the resolution cannot give, in the order of the
  /// project store.
  let failures: [Failure]

  /// The folder of the project store of `settingsStore`: the projects
  /// folder of its home (``AgentHome/projectsDirectory``), one file for
  /// each project.
  ///
  /// - Parameter settingsStore: The store whose settings folders give the
  ///   home.
  /// - Returns: The projects folder.
  static func projectsDirectory(of settingsStore: SettingsStore) -> URL {
    settingsStore.settingsFolders.home.projectsDirectory
  }

  /// Reads the project store of `settingsStore` and resolves the
  /// recording root of each registered project.
  ///
  /// The call writes no log record. Each caller reports the failures in
  /// its own way: the agent logs them, and the CLI writes them to stderr.
  ///
  /// - Parameter settingsStore: The store that gives the projects folder
  ///   and the settings of each project.
  /// - Returns: The roots, and each failure.
  static func resolve(in settingsStore: SettingsStore) async -> RegisteredRecordingRoots {
    let projects: [ProjectRecord]
    do {
      projects = try ProjectStore(directory: projectsDirectory(of: settingsStore)).projects()
    } catch {
      return RegisteredRecordingRoots(roots: [], failures: [.registryUnreadable(error)])
    }
    var roots: [URL] = []
    var failures: [Failure] = []
    let cache = settingsStore.recordingRootCache
    let cursor = await settingsStore.changeCursor()
    for project in projects {
      let directory = URL(fileURLWithPath: project.path, isDirectory: true)
      if let root = cache.root(of: directory, at: cursor) {
        roots.append(root)
        continue
      }
      do {
        cache.countSettingsLoad()
        let root = try await LoadedSessionContext.load(
          workingDirectory: directory, from: settingsStore
        ).transcriptRoot
        cache.keep(root, of: directory, at: cursor)
        roots.append(root)
      } catch {
        failures.append(.projectUnreadable(project: directory, error: error))
      }
    }
    return RegisteredRecordingRoots(roots: roots, failures: failures)
  }
}

/// The recording root of each registered project, kept with the change cursor of the settings
/// store at which the settings of the project gave it.
///
/// The root of a project comes from its settings, and only a change of the settings can move
/// it. Each change moves the change cursor of the store (``SettingsStore/changeCursor()``), so a
/// root kept at the current cursor is the root that a new load gives, and the resolution does
/// not load the settings again. The project store of a home holds each project that ever had a
/// session, and the transcript search, the session directory, Empty Trash and the snapshot
/// inventory read the roots again and again: a full settings load of each project at each read
/// held the CPU for minutes.
final class RecordingRootCache: Sendable {
  /// A root and the cursor at which the settings gave it.
  private struct Entry {
    let root: URL
    let cursor: String
  }

  /// The kept root of each project, by its path.
  private let entries = Mutex<[String: Entry]>([:])

  /// The count of the settings loads of the resolution, for the tests.
  private let loads = Mutex<Int>(0)

  /// The count of the settings loads that the resolution made.
  var settingsLoads: Int {
    loads.withLock { $0 }
  }

  /// The kept root of `project`, when the settings gave it at `cursor`.
  ///
  /// - Parameters:
  ///   - project: The working directory of the project.
  ///   - cursor: The change cursor of the store now.
  /// - Returns: The root, or `nil` when no root is kept at this cursor.
  func root(of project: URL, at cursor: String) -> URL? {
    entries.withLock { entries in
      guard let entry = entries[project.standardizedFileURL.path], entry.cursor == cursor else {
        return nil
      }
      return entry.root
    }
  }

  /// Keeps the root that the settings of `project` gave at `cursor`.
  ///
  /// - Parameters:
  ///   - root: The recording root.
  ///   - project: The working directory of the project.
  ///   - cursor: The change cursor of the store at the load.
  func keep(_ root: URL, of project: URL, at cursor: String) {
    entries.withLock { $0[project.standardizedFileURL.path] = Entry(root: root, cursor: cursor) }
  }

  /// Counts one settings load of the resolution.
  func countSettingsLoad() {
    loads.withLock { $0 += 1 }
  }
}

import ACPImport
import Foundation
import FoundationModelsExtras

/// One row of a query of ``ExternalSessionIndex``: the summary of a session and the root of
/// its source.
struct LocatedExternalSession: Sendable, Equatable {
  /// The summary of the session.
  let summary: ExternalSessionSummary

  /// The root of the source agent of the session.
  let root: URL

  /// The session file.
  var file: URL { root.appendingPathComponent(summary.path) }

  /// The id of the row in a page cursor: the path of its file, relative to the root of its
  /// source.
  var pageID: String { summary.path }

  /// The order value of the row in a page: its ``ExternalSessionSummary/displayDate`` in
  /// milliseconds, so a cursor holds it with no loss.
  var pageDate: Int64 { TranscriptStore.milliseconds(of: summary.displayDate) }

  /// The order of a page (`ListPaging.page`): the newest date first, then the path, also
  /// descending.
  static let pageOrder = PageOrder<LocatedExternalSession>(descending: true) { row in
    .integer(row.pageDate)
  }

  /// True when the first row comes before the second row in ``pageOrder``.
  ///
  /// - Parameters:
  ///   - first: The first row.
  ///   - second: The second row.
  /// - Returns: True when `first` comes first.
  static func isNewer(_ first: LocatedExternalSession, than second: LocatedExternalSession)
    -> Bool
  {
    (first.pageDate, first.pageID) > (second.pageDate, second.pageID)
  }
}

/// The test of a query with a folder (D212, section 4.5): an entry matches when its `cwd` is
/// the folder, or when it has no `cwd` and its project folder is the project folder of the
/// folder. The project key loses information, thus the `cwd` decides when an entry has one.
///
/// Claude Code names a project folder from the working folder of its process, which has no
/// symbolic link (`/private/tmp/proj`, not `/tmp/proj`). Thus the project key of the match
/// comes from the `realpath` of the folder. `URL.resolvingSymlinksInPath()` is not that path:
/// it removes the `/private` prefix, and it does not resolve a folder that does not exist.
struct ExternalSessionFolderMatch: Sendable, Equatable {
  /// The paths of the folder: the standardized path and the path with the symbolic links
  /// resolved.
  let paths: Set<String>

  /// The project key of the folder, from its resolved path. The read queue and the find of
  /// one project folder use it.
  let projectKey: String

  /// The project keys that an entry with no `cwd` can have: the keys of the resolved path and
  /// of the standardized path.
  let projectKeys: Set<String>

  /// Makes the match of a folder. The init resolves the symbolic links of the folder, thus it
  /// runs before a call into the index, never in its isolation.
  ///
  /// - Parameter folder: The folder.
  init(folder: URL) {
    let resolved = URL(fileURLWithPath: Self.realPath(of: folder), isDirectory: true)
    self.paths = [folder.standardizedFileURL.path, folder.canonicalPath, resolved.path]
    self.projectKey = ImportSourceAgent.projectKey(of: resolved)
    self.projectKeys = [projectKey, ImportSourceAgent.projectKey(of: folder)]
  }

  /// The `realpath` of a folder: the symbolic links of its nearest folder that exists are
  /// resolved, and the components that do not exist follow with no change.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The resolved path.
  static func realPath(of folder: URL) -> String {
    let standardized = folder.standardizedFileURL
    let components = standardized.pathComponents
    for count in stride(from: components.count, to: 0, by: -1) {
      let existing = NSString.path(withComponents: Array(components.prefix(count)))
      guard let resolved = realpath(existing, nil) else { continue }
      defer { free(resolved) }
      let rest = components.dropFirst(count)
      return ([String(cString: resolved)] + rest).joined(separator: "/")
        .replacingOccurrences(of: "//", with: "/")
    }
    return standardized.path
  }

  /// True when an entry matches the folder.
  ///
  /// - Parameter entry: The entry.
  /// - Returns: True for a match.
  func matches(_ entry: ExternalSessionIndexEntry) -> Bool {
    guard let cwdPath = entry.cwdPath else {
      return entry.summary.projectKey.map(projectKeys.contains) ?? false
    }
    return paths.contains(cwdPath)
  }
}

/// One item of a batch of a watch, as the task of the events of a root reads it.
struct ExternalSessionEventItem: Sendable {
  /// The path of the item, relative to the root.
  let path: String

  /// The components of ``path``.
  let components: [String]

  /// The kind of the item, or `nil` when the item is gone.
  let kind: ExternalSessionItemKind?

  /// The entry in the state `found` of a session file that exists, or `nil` for each other
  /// item.
  let entry: ExternalSessionIndexEntry?
}

/// One change of the index, for the subscribers of ``ExternalSessionIndex``.
struct ExternalSessionIndexEvent: Sendable {
  /// The entries that a read added or changed, in the state `read`.
  let changed: [ExternalSessionIndexEntry]

  /// The entries whose files are gone.
  let removed: [ExternalSessionIndexEntry]

  /// The progress of the index after the change.
  let indexState: ExternalSessionIndexState

  /// True when the change completed the build: the index read each file that it found.
  let completesBuild: Bool

  /// The sources whose root the change removed with each of its entries: a Remove Access, a new
  /// root of the source, or a rebuild.
  var removedSources: Set<ImportSourceAgent> = []

  /// The change for a subscriber of one folder, or of each folder.
  ///
  /// - Parameter match: The folder of the subscriber, or `nil` for each folder.
  /// - Returns: The change, or `nil` when it holds nothing for the folder and does not
  ///   complete the build.
  func change(for match: ExternalSessionFolderMatch?) -> ExternalSessionChange? {
    let changedRows = match.map { changed.filter($0.matches) } ?? changed
    let removedRows = match.map { removed.filter($0.matches) } ?? removed
    guard match == nil || !changedRows.isEmpty || !removedRows.isEmpty || completesBuild else {
      return nil
    }
    return ExternalSessionChange(
      changed: changedRows.map(\.summary), removed: removedRows.map(\.summary.id),
      indexState: indexState)
  }
}

/// One part of a change of the external sessions.
enum ExternalSessionChangeKey: Hashable, Sendable {
  /// The row of a session that is new or changed.
  case changed(ExternalSessionID)

  /// The session that went away.
  case removed(ExternalSessionID)

  /// The source whose root went away.
  case removedSource(ImportSourceAgent)

  /// The end of the build.
  case completesBuild

  /// The progress of the index. Each change has it.
  case progress
}

extension ExternalSessionIndexEvent: SubscriberEvent {
  /// Each row, each source and the end of the build of this event, and its progress.
  var replacementKeys: [ExternalSessionChangeKey] {
    changed.map { .changed($0.summary.id) } + removed.map { .removed($0.summary.id) }
      + removedSources.map { .removedSource($0) } + (completesBuild ? [.completesBuild] : [])
      + [.progress]
  }

  /// A newer event replaces the changed rows, the removed rows and the removed sources that it
  /// has too, and the progress. The end of the build stays until a newer event has it: a
  /// subscriber of one folder gets the end of the build only from this event.
  ///
  /// - Parameter newer: An event that came after this one.
  /// - Returns: This event with the remaining parts, or `nil` when none remains.
  func remainder(after newer: ExternalSessionIndexEvent) -> ExternalSessionIndexEvent? {
    let rest = ExternalSessionIndexEvent(
      changed: changed.without(Set(newer.changed.map(\.summary.id)), by: \.summary.id),
      removed: removed.without(Set(newer.removed.map(\.summary.id)), by: \.summary.id),
      indexState: indexState, completesBuild: completesBuild && !newer.completesBuild,
      removedSources: removedSources.subtracting(newer.removedSources))
    let isReplaced =
      rest.changed.isEmpty && rest.removed.isEmpty && rest.removedSources.isEmpty
      && !rest.completesBuild
    return isReplaced ? nil : rest
  }
}

extension ExternalSessionChange: SubscriberEvent {
  /// Each session of this change, and its progress.
  var replacementKeys: [ExternalSessionChangeKey] {
    changed.map { .changed($0.id) } + removed.map { .removed($0) } + [.progress]
  }

  /// A newer change replaces the changed and the removed sessions that it has too, and the
  /// progress.
  ///
  /// - Parameter newer: A change that came after this one.
  /// - Returns: This change with the remaining sessions, or `nil` when none remains.
  func remainder(after newer: ExternalSessionChange) -> ExternalSessionChange? {
    var rest = self
    rest.changed = changed.without(Set(newer.changed.map(\.id)), by: \.id)
    rest.removed = removed.without(Set(newer.removed), by: \.self)
    return rest.changed.isEmpty && rest.removed.isEmpty ? nil : rest
  }
}

/// An error of a query of ``ExternalSessionIndex``.
enum ExternalSessionIndexError: Error, Equatable, CustomStringConvertible {
  /// The query names a source agent that the index does not know.
  case unknownSource(String)

  /// The text of the error.
  var description: String {
    switch self {
    case .unknownSource(let source):
      let known = ImportSourceAgent.allCases.map(\.rawValue).joined(separator: ", ")
      return "the source \(source) is not a source of external sessions. The sources are: \(known)"
    }
  }
}

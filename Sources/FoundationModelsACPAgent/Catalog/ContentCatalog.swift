import FoundationModelsACP

/// The content catalog of a host (D214): the neutral records of the things that the host can
/// put in Spotlight. This package does not import Core Spotlight. The host makes the items from
/// the records, and it only reads: it cannot change a thing through these values.
///
/// Each part has a stamp for each domain (``ContentStamp``), the records of a domain, one record
/// by its id, and a change stream. The host compares the stamps with the stamps that it keeps,
/// and reads the records only of a domain whose stamp changed.
public struct ContentCatalog: Sendable {
  /// The sessions (part 1): one record for each session of a folder that the host can read.
  public let sessions: SessionContentCatalog

  /// The turns of each session (part 2): its stamps, its turns and its change stream.
  public let turns: TranscriptSearchChanges

  /// The typed sessions of other agents (part 5), for each source with a root.
  public let externalSessions: ExternalSessionContentCatalog

  /// The agents, the skills and the MCP servers of the user level and of each known folder
  /// (part 4). Rules have no records until a reader of rules exists (D63).
  public let library: LibraryContentCatalog

  /// The setting `spotlight.enabled` of each known folder (part 6).
  public let folderSettings: SpotlightFolderSettings

  /// The boards and the tasks of each known folder (part 3), through the source that the host
  /// gives (``RoutedACPAgent/useBoardContentSource(_:)``).
  public let boards: BoardContentCatalog
}

/// One change of a part of the content catalog. The changes that a subscriber did not read wait
/// in its change stream. A newer change replaces the waiting change of the same kind of the same
/// record or domain, so the subscriber always gets the newest record.
public enum ContentCatalogChange<Domain: Hashable & Sendable, Record: Identifiable & Sendable>:
  Sendable
where Record.ID: Sendable {
  /// These records of the domain are new or changed.
  case changed(Domain, [Record])

  /// The records with these ids went away from the domain.
  case removed(Domain, [Record.ID])

  /// The domain went away with each of its records.
  case domainRemoved(Domain)
}

extension ContentCatalogChange: Equatable where Record: Equatable {}

extension ContentCatalogChange: SubscriberEvent {
  /// One part of a change.
  enum ReplacementKey: Hashable, Sendable {
    /// The record of a domain that is new or changed.
    case changed(Domain, Record.ID)

    /// The record that went away from a domain.
    case removed(Domain, Record.ID)

    /// The domain that went away.
    case domainRemoved(Domain)
  }

  /// Each record, each id or the domain of this change.
  var replacementKeys: [ReplacementKey] {
    switch self {
    case .changed(let domain, let records): records.map { .changed(domain, $0.id) }
    case .removed(let domain, let ids): ids.map { .removed(domain, $0) }
    case .domainRemoved(let domain): [.domainRemoved(domain)]
    }
  }

  /// A newer change replaces each record or id of an older change of the same kind and the same
  /// domain that it has too.
  ///
  /// - Parameter newer: A change that came after this one.
  /// - Returns: This change with the remaining records or ids, or `nil` when none remains.
  func remainder(after newer: Self) -> Self? {
    switch (self, newer) {
    case (.changed(let domain, let records), .changed(let newDomain, let newRecords))
    where domain == newDomain:
      let rest = records.without(Set(newRecords.map(\.id)), by: \.id)
      return rest.isEmpty ? nil : .changed(domain, rest)
    case (.removed(let domain, let ids), .removed(let newDomain, let newIDs))
    where domain == newDomain:
      let rest = ids.without(Set(newIDs), by: \.self)
      return rest.isEmpty ? nil : .removed(domain, rest)
    case (.domainRemoved(let domain), .domainRemoved(let newDomain)) where domain == newDomain:
      return nil
    case (.changed, _), (.removed, _), (.domainRemoved, _):
      return self
    }
  }
}

extension RoutedACPAgent {
  /// The content catalog of this server for its host (D214). The host only reads through it.
  public nonisolated var contentCatalog: ContentCatalog {
    ContentCatalog(
      sessions: SessionContentCatalog(
        directory: sessionDirectory, readableFolder: transcriptSearchIndex.readableFolder,
        removals: contentRemovalFeed),
      turns: transcriptSearchChanges,
      externalSessions: ExternalSessionContentCatalog(index: sessionImporter.index),
      library: LibraryContentCatalog(
        settingsFolders: settingsFolders, store: settingsStore, directory: sessionDirectory,
        readableFolder: transcriptSearchIndex.readableFolder, watches: libraryWatches),
      folderSettings: SpotlightFolderSettings(store: settingsStore),
      boards: BoardContentCatalog(
        directory: sessionDirectory, readableFolder: transcriptSearchIndex.readableFolder,
        source: boardContentSource.source, given: boardContentSource.given))
  }
}

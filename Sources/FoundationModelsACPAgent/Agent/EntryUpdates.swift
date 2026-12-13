import FoundationModelsACP

/// One entry of a retained history, with the updates that make it in an empty engine.
struct EntryUpdates {
  /// The entry, with its merged state.
  let entry: SessionEntry

  /// The updates that make the entry, in order. An entry can have more than one.
  let updates: [SessionUpdate]

  /// The entries of a transcript, each with its updates.
  ///
  /// The key of the pair is the id of the entry. An empty engine that applies the updates makes
  /// the entries again with the same ids (`SessionMergeEngine.transcriptUpdates`), and it tells
  /// which entry each update changes. Thus the number of updates of an entry has no effect on the
  /// other entries.
  ///
  /// The id of an entry with no wire id (`SessionEntry.ID.unidentified(position:)`) is only its
  /// position, and an entry with no update moves the positions after it. No later update can name
  /// such an entry, so it always has exactly one update. Thus the entries with no wire id are the
  /// same entries in the same order in the two transcripts, and they pair in that order.
  ///
  /// - Parameters:
  ///   - entries: The entries of the transcript, in order.
  ///   - updates: The updates that make the entries in an empty engine, in order.
  /// - Returns: One element for each entry, in the order of the entries. An update that changes no
  ///   entry is in no element.
  static func pairs(of entries: [SessionEntry], with updates: [SessionUpdate]) -> [EntryUpdates] {
    var replay = TerminalOutputFiles.engine()
    var updatesByID: [SessionEntry.ID: [SessionUpdate]] = [:]
    for update in updates {
      guard let id = replay.apply(update).entryID else { continue }
      updatesByID[id, default: []].append(update)
    }
    var unidentified = replay.entries.lazy.map(\.id).filter(\.isUnidentified).makeIterator()
    return entries.map { entry in
      let key = entry.id.isUnidentified ? unidentified.next() : entry.id
      return EntryUpdates(entry: entry, updates: key.flatMap { updatesByID[$0] } ?? [])
    }
  }
}

extension SessionMergeEngine.Change {
  /// The id of the entry that the update added or changed, or `nil` for a change of the session
  /// state and for a notice.
  fileprivate var entryID: SessionEntry.ID? {
    switch self {
    case .entryAdded(_, let entry), .entryChanged(_, let entry):
      return entry.id
    case .availableCommandsChanged, .configOptionsChanged, .usageChanged, .agentStateChanged,
      .sessionInfoChanged, .subagentChanged, .notice:
      return nil
    }
  }
}

extension SessionEntry.ID {
  /// Whether the entry has no wire id, so that its id is only its position.
  fileprivate var isUnidentified: Bool {
    if case .unidentified = self {
      return true
    }
    return false
  }
}

extension SessionMergeEngine {
  /// Each entry of this history with the updates that make it, in transcript order
  /// (``EntryUpdates/pairs(of:with:)``).
  var entryUpdates: [EntryUpdates] {
    EntryUpdates.pairs(of: entries, with: transcriptUpdates)
  }

  /// The merged state of each tool call of this history, in transcript order.
  var toolCalls: [ToolCallUpdate] {
    entries.compactMap { entry in
      guard case .toolCall(let call) = entry.kind else { return nil }
      return call
    }
  }
}

extension [EntryUpdates] {
  /// The updates that make the entry with an id.
  ///
  /// - Parameter id: The id of the entry.
  /// - Returns: The updates, in order. It is empty when no entry has the id.
  func updates(of id: SessionEntry.ID) -> [SessionUpdate] {
    first { $0.entry.id == id }?.updates ?? []
  }
}

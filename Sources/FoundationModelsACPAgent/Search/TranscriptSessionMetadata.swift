import Foundation
import FoundationModelsExtras
import FoundationModelsMetadataRegistry

/// The facts of one session that its session item of the transcript search holds (D207 (b)
/// (1)): the name, the slug, the tags, the folder, the agent, the recap (D206), the last summary
/// (ROUTER-9), the archive state and the dates.
///
/// The host gives them to ``TranscriptSearchIndex/index(session:chunks:metadata:)``. The agent
/// takes them from the session directory (``init(summary:)``), and the Mac app from the sessions
/// that it shows.
public struct TranscriptSessionMetadata: Codable, Hashable, Sendable {
  /// The name of the session (D199): its title, or an empty text when it has none.
  public let name: String

  /// The slug of the session (D199).
  public let slug: String

  /// The tags of the session, in sorted order, so the same tags always give the same block.
  public let tags: [String]

  /// The working folder of the session.
  public let folder: URL

  /// The display name of the agent of the session, or `nil`.
  public let agentName: String?

  /// The recap of the session (D206), or `nil`.
  public let recap: String?

  /// The last final reply of the session, cut to a fixed length (ROUTER-9), or `nil`.
  public let lastSummary: String?

  /// The id of the agent of the session (`SessionSummary.agentID`), or `nil` when the host does
  /// not know it.
  public let agentID: String?

  /// True when the session is archived (D204).
  public let isArchived: Bool

  /// The date when the session was made, to the millisecond, or `nil`.
  public let created: Date?

  /// The date of the last change of the session, to the millisecond, or `nil`.
  public let updated: Date?

  /// Makes the facts of a session.
  ///
  /// - Parameters:
  ///   - name: The name of the session.
  ///   - slug: The slug of the session.
  ///   - tags: The tags of the session, in any order. The facts keep them in sorted order.
  ///   - folder: The working folder of the session.
  ///   - agentName: The display name of the agent, or `nil`.
  ///   - recap: The recap, or `nil`.
  ///   - lastSummary: The last summary, or `nil`.
  ///   - agentID: The id of the agent, or `nil`. The default is `nil`.
  ///   - isArchived: True when the session is archived. The default is `false`.
  ///   - created: The date when the session was made, or `nil`. The default is `nil`.
  ///   - updated: The date of the last change of the session, or `nil`. The default is `nil`.
  ///
  /// The facts keep each date to the nearest millisecond (`DateTime` of FoundationModelsExtras),
  /// the precision of the record of a session. Thus the facts of a live session and the facts
  /// that a reconcile reads from its record are equal.
  public init(
    name: String, slug: String, tags: [String], folder: URL, agentName: String?, recap: String?,
    lastSummary: String?, agentID: String? = nil, isArchived: Bool = false, created: Date? = nil,
    updated: Date? = nil
  ) {
    self.name = name
    self.slug = slug
    self.tags = tags.sorted()
    self.folder = folder
    self.agentName = agentName
    self.recap = recap
    self.lastSummary = lastSummary
    self.agentID = agentID
    self.isArchived = isArchived
    self.created = created.map { DateTime($0).date }
    self.updated = updated.map { DateTime($0).date }
  }

  /// Makes the facts of a session of the session directory: its title as the name, and its slug,
  /// tags, working folder, agent name, recap, last summary, agent id, archive state and dates.
  ///
  /// - Parameter summary: The summary of the session in the directory.
  public init(summary: SessionSummary) {
    self.init(
      name: summary.title ?? "", slug: summary.slug, tags: Array(summary.tags),
      folder: summary.workingDirectory, agentName: summary.agentName, recap: summary.recap,
      lastSummary: summary.lastSummary, agentID: summary.agentID,
      // A session in the Trash has the search key `trashed` of the registry, so the default
      // of each catalog (`not:trashed`) hides it.
      isArchived: summary.state == .trashed, created: summary.createdAt,
      updated: summary.updatedAt)
  }

  /// The lines of the block of the session item: the name, the slug, the tags, the folder, the
  /// agent name, the recap and the last summary, one on each line. A fact that the session does
  /// not have is an empty line, so each fact always has the same line.
  var blockLines: [String] {
    [
      name, slug, tags.joined(separator: " "), folder.path, agentName ?? "", recap ?? "",
      lastSummary ?? "",
    ]
  }

  /// The metadata of the session item (D207 (b) (1)), and of the session as the parent of its
  /// chunk items: `name` (the title), `aliases` (the slug), `tags`, `folder` (the standard path),
  /// the keys of the agent (``agentKeys``), `trashed`, `description` (the recap), `created` and
  /// `updated`. A fact that the session does not have gives no key.
  var searchMetadata: SearchMetadata {
    var values: [String: MetadataValue] = [
      SearchMetadata.Key.aliases: .text(slug),
      SearchMetadata.Key.tags: .list(tags.map(MetadataValue.text)),
      TranscriptSearchKey.folder: .text(folder.standardizedFileURL.path),
      SearchMetadata.Key.trashed: .bool(isArchived),
    ]
    values[SearchMetadata.Key.name] = name.isEmpty ? nil : .text(name)
    values[SearchMetadata.Key.description] = recap.map(MetadataValue.text)
    values.merge(agentKeys) { own, _ in own }
    values[SearchMetadata.Key.created] = created.map(MetadataValue.date)
    values[SearchMetadata.Key.updated] = updated.map(MetadataValue.date)
    return SearchMetadata(values)
  }

  /// The keys of the agent of the session (the decision of the user, 2026-12-08): `agent.id`
  /// with the id, `agent.name` with the display name, and `agent` with both, so `agent:<text>`
  /// matches the name or the id. The registry gives this one form of a reference to another
  /// noun (`SearchMetadata.noun(_:id:name:)`), the same keys as its `SearchableSession`.
  ///
  /// A session whose agent has no id gives no key: the host does not know the agent.
  var agentKeys: [String: MetadataValue] {
    agentID.map { SearchMetadata.noun(SearchableSession.agentNoun, id: $0, name: agentName) }
      ?? [:]
  }
}

/// The metadata keys of the transcript search items that are not keys of
/// `SearchMetadata.Key`. They are the names of the facts that the items give to the registry,
/// not a syntax: the registry tests each key of a query the same way for each noun.
enum TranscriptSearchKey {
  /// The working folder of a session, as its standard path.
  static let folder = "folder"

  /// The keys of the agent of a session: `agent`, `agent.id` and `agent.name`. The registry
  /// does not name them alone, so this list takes them from the one form of the registry
  /// (`SearchMetadata.noun(_:id:name:)`) for an agent with an id and a name.
  static let agentKeys = Set(
    SearchMetadata.noun(SearchableSession.agentNoun, id: agentKeySample, name: agentKeySample)
      .keys)

  /// A non-blank text for the id and the name in ``agentKeys``: the noun gives `agent.name` only
  /// for a name that is not blank. Only the keys are kept, not this text.
  private static let agentKeySample = "agent"

  /// The kind of a chunk: `user`, `agent`, `message`, `tool`, `plan` or `thought`.
  static let from = "from"

  /// The sender of a message from another session.
  static let author = "author"
}

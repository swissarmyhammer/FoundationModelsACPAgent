import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The index with no folder (^3t28k95): the searcher keeps its catalog in memory only. The index
/// reads no stored catalog and writes no catalog, and search works as in an index with a folder.
@Suite struct TranscriptSearchInMemoryIndexTests {
  // MARK: - Constants

  /// The session that the tests index.
  private static let sessionId = SessionId(rawValue: "01KAXN6R4M8ZJ0C2W3Q5T7V9YB")

  /// A word that only the agent message of ``sessionId`` holds.
  private static let chunkWord = "quokka"

  /// A word with the same meaning as "island" for ``WordBucketEmbedding``: the two words go into
  /// the same bucket. The chunks of the tests do not hold the word or one of its trigrams.
  private static let abodeWord = "abode"

  /// The metadata of ``sessionId``.
  private static let metadata = TranscriptSessionMetadata(
    name: "Zoo research", slug: "zoo-research", tags: [],
    folder: URL(fileURLWithPath: "/projects/zoo", isDirectory: true), agentName: nil, recap: nil,
    lastSummary: nil)

  // MARK: - Fixtures

  /// The chunks of a transcript of one user message and one agent message about the quokka.
  private static let chunks = SessionMergeEngine(replaying: [
    .userMessage(
      UserMessage(
        messageId: MessageId(rawValue: "user-1"),
        content: .value([.text(TextContent(text: "Where do they live?"))]))),
    .agentMessageChunk(
      ContentChunk(
        content: .text(TextContent(text: "The \(chunkWord) lives on an island.")),
        messageId: MessageId(rawValue: "agent-1"))),
  ]).searchChunks

  /// The id of the chunk item of the agent message of ``sessionId``.
  /// The id of the chunk of the agent message: message 2, after the user message.
  private static let agentChunkID = "\(sessionId.rawValue)/2"

  /// An index with no folder, with ``sessionId`` in it.
  ///
  /// - Parameter embedder: The embedder of the index, or `nil` for the keyword signals only.
  /// - Returns: The index.
  private static func makeFilledIndex(embedder: (any PooledEmbedding)?) async
    -> TranscriptSearchIndex
  {
    let index = TranscriptSearchIndex(
      folder: nil, embedder: embedder, modelID: nil, readableFolder: { _ in true })
    await index.load()
    await index.index(session: sessionId, chunks: chunks, metadata: metadata)
    // The searcher embeds in the background: the cosine signal needs each vector.
    await index.waitForEmbeddings()
    return index
  }

  // MARK: - Search

  /// A word of a chunk finds the chunk item of that chunk first.
  @Test func aWordOfAChunkFindsTheChunk() async throws {
    let index = await Self.makeFilledIndex(embedder: nil)

    #expect(try await index.matches(for: Self.chunkWord).first?.id == Self.agentChunkID)
  }

  /// A word with the same meaning as a word of a chunk, and none of the words of the chunk,
  /// finds the chunk item through the cosine signal.
  @Test func aWordWithTheSameMeaningFindsTheChunk() async throws {
    let index = await Self.makeFilledIndex(embedder: WordBucketEmbedding())

    #expect(try await index.matches(for: Self.abodeWord).map(\.id).contains(Self.agentChunkID))
  }

  // MARK: - No file

  /// The index has no folder and gives its searcher no persistence, so the searcher reads no
  /// stored catalog and writes no catalog.
  @Test func theIndexHasNoFolderAndNoPersistence() async {
    let index = await Self.makeFilledIndex(embedder: nil)

    #expect(index.folder == nil)
    #expect(index.persistence == nil)
  }

  /// A second index with no folder finds nothing of the first index: the first index kept its
  /// catalog in memory only, so no shared file holds it.
  @Test func aSecondIndexWithNoFolderFindsNothingOfTheFirst() async throws {
    let first = await Self.makeFilledIndex(embedder: nil)
    await first.waitForSaves()

    let second = TranscriptSearchIndex(
      folder: nil, embedder: nil, modelID: nil, readableFolder: { _ in true })
    await second.load()

    #expect(try await second.matches(for: Self.chunkWord).isEmpty)
  }

  // MARK: - Saves

  /// `waitForSaves()` returns after a change, and the index keeps the change.
  @Test func waitForSavesReturnsAfterAChange() async throws {
    let index = await Self.makeFilledIndex(embedder: nil)

    await index.waitForSaves()

    #expect(try await index.matches(for: Self.chunkWord).first?.id == Self.agentChunkID)
  }
}

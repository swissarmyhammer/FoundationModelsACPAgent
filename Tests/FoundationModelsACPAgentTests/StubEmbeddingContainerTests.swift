import FoundationModelsACP
import FoundationModelsMetadataRegistry
import Testing

@testable import FoundationModelsACPAgent

/// The stub embedder tells the registry its token limit and its token counts, as a real
/// embedder does. Then the transcript search of a stub agent writes no warning to stderr, and a
/// spawned stub agent keeps an empty stderr (the integration suites of the interrupt assert that).
@Suite struct StubEmbeddingContainerTests {
  /// The session of the indexed message.
  private static let sessionId = SessionId(rawValue: "01KAXN6R4M8ZJ0C2W3Q5T7V9YB")

  /// The search items of one agent message.
  private static var items: [TranscriptSearchItem] {
    SessionMergeEngine(replaying: [
      .agentMessageChunk(
        ContentChunk(
          content: .text(TextContent(text: "The quokka lives on an island.")),
          messageId: MessageId(rawValue: "agent-1")))
    ]).searchChunks.map { TranscriptSearchItem(chunk: $0, session: sessionId) }
  }

  /// An index build over the stub embedder reports no unknown token limit.
  @Test func anIndexBuildOverTheStubEmbedderReportsNoUnknownTokenLimit() async {
    let diagnostics = DiagnosticRecorder()

    _ = await MetadataIndex.build(
      items: Self.items, embedder: StubEmbeddingContainer(),
      onDiagnostic: { diagnostics.record($0) })

    #expect(!diagnostics.all.contains(.embeddingTokenLimitUnknown))
  }
}

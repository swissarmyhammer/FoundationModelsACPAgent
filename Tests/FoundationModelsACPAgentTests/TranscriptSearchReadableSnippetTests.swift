import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsMetadataRegistry
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The snippets of the transcript search show readable text: no raw JSON of a tool call, no
/// Markdown marks, a URL as its host, a matched word in each snippet, and no snippet that is only
/// the title of a tool call. The ranking reads the same readable text. The transcripts are
/// synthetic, and the real chunker of FoundationModelsACP makes their chunks.
@Suite struct TranscriptSearchReadableSnippetTests {
  // MARK: - Constants

  /// The session with the tool calls and the agent message.
  private static let newsSession = SessionId(rawValue: "01KAXN6R4M8ZJ0C2W3Q5T7V9ZA")

  /// The folder of ``newsSession``.
  private static let newsFolder = URL(fileURLWithPath: "/projects/news", isDirectory: true)

  /// The word that the search results of the tool calls and the agent message hold.
  private static let quillonWord = "quillon"

  /// The word that only the last item of the long tool output holds.
  private static let rareWord = "zanderfin"

  /// The tool call with the search results as JSON.
  private static let searchCall = "call-search"

  /// The tool call with JSON in a JSON string.
  private static let fetchCall = "call-fetch"

  /// The tool call whose output has no string.
  private static let runCall = "call-run"

  /// The tool call with a long JSON output that the chunker cuts.
  private static let longCall = "call-long"

  /// The title of ``runCall``.
  private static let runTitle = "runCode"

  /// The number of items of the long tool output.
  private static let longItemCount = 40

  /// The raw forms that a snippet must not hold.
  private static let rawForms = [#"",""#, #"\/"#, #"\""#, #"\n"#, "**", "](", #""url""#, "https://"]

  // MARK: - Fixtures

  /// The JSON text of a string.
  ///
  /// - Parameter text: The string.
  /// - Returns: The JSON text.
  private static func json(_ text: String) -> String {
    let data = (try? JSONEncoder().encode(text)) ?? Data()
    return String(decoding: data, as: UTF8.self)
  }

  /// The wire update of a user message.
  private static func user(_ id: String, _ text: String) -> String {
    #"{"sessionUpdate":"user_message_chunk","messageId":"\#(id)","content":{"type":"text","text":\#(json(text))}}"#
  }

  /// The wire update of an agent message.
  private static func agent(_ id: String, _ text: String) -> String {
    #"{"sessionUpdate":"agent_message_chunk","messageId":"\#(id)","content":{"type":"text","text":\#(json(text))}}"#
  }

  /// The wire update of a completed tool call with one text content.
  private static func tool(_ id: String, _ title: String, output: String) -> String {
    let content = #"[{"type":"content","content":{"type":"text","text":\#(json(output))}}]"#
    return #"{"sessionUpdate":"tool_call_update","toolCallId":"\#(id)","title":\#(json(title)),"status":"completed","content":\#(content)}"#
  }

  /// The JSON output of the search tool, with escaped slashes as a JSON encoder of a tool writes
  /// them.
  private static let searchOutput =
    #"[{"title":"Quillon joins Harbor Affairs","url":"https:\/\/news.example.com\/2026\/digital\/news\/quillon-story"},{"title":"Dock report","url":"https:\/\/dock.example.com\/a"}]"#

  /// The output of the fetch tool: JSON in a JSON string.
  private static let fetchOutput =
    #"{"output":"{\n \"results\": [{\"snippet\": \"Quillon has ties to the shipbuilder\",\n \"url\": \"https:\/\/www.example.org\/2026\/11\/quillon.html\"}]}"}"#

  /// The Markdown text of the agent message.
  private static let agentText =
    "Growth was **12.7%** for **Quillon**, see [the report](https://report.example.com/q3)."

  /// The long JSON output: items with titles and URLs, with ``rareWord`` only in the last.
  private static var longOutput: String {
    let items = (0..<longItemCount).map { number in
      let topic = number == longItemCount - 1 ? rareWord : "boats"
      return #"{"title":"Item number \#(number) about \#(topic)","url":"https:\/\/example.com\/items\/\#(number)"}"#
    }
    return "[" + items.joined(separator: ",") + "]"
  }

  /// The chunks of the synthetic transcript, from the real chunker.
  ///
  /// - Returns: The chunks.
  /// - Throws: An error when a wire update does not decode.
  private static func chunks() throws -> [SessionSearchChunk] {
    let updates = [
      user("u1", "Find news about the harbor."),
      tool(searchCall, "webSearch", output: searchOutput),
      tool(fetchCall, "fetchPage", output: fetchOutput),
      agent("a1", agentText),
      tool(runCall, runTitle, output: #"{"exitCode":0,"ok":true}"#),
      tool(longCall, "listItems", output: longOutput),
    ]
    let decoded = try updates.map { try JSONDecoder().decode(SessionUpdate.self, from: Data($0.utf8)) }
    return SessionSearchChunker.chunks(of: SessionMergeEngine(replaying: decoded).entries)
  }

  /// An index with the synthetic session.
  ///
  /// - Parameters:
  ///   - label: The label of the folder of the index.
  ///   - embedder: The embedder of the index.
  /// - Returns: The index.
  /// - Throws: An error when a wire update does not decode.
  private static func makeIndex(label: String, embedder: TranscriptSearchTests.Embedder) async throws
    -> TranscriptSearchIndex
  {
    let index = TranscriptSearchIndex(
      folder: makeResolvedDirectory(label: "ReadableSnippet-\(label)-\(embedder.rawValue)"),
      embedder: embedder.embedder, modelID: nil, readableFolder: { _ in true })
    await index.load()
    await index.index(
      session: newsSession, chunks: try chunks(),
      metadata: TranscriptSessionMetadata(
        name: "Harbor news", slug: "harbor-news", tags: [], folder: newsFolder, agentName: nil,
        recap: nil, lastSummary: nil))
    return index
  }

  /// The hits of a query over the synthetic session.
  ///
  /// - Parameters:
  ///   - text: The text of the query.
  ///   - index: The index.
  /// - Returns: The hits of the one session, or none.
  /// - Throws: An error of the parse or the search.
  private static func hits(of text: String, in index: TranscriptSearchIndex) async throws
    -> [SessionSearchHit]
  {
    let request = SessionQueryRequest(
      query: try SearchQuery(parsing: text, timeZone: TimeZone(identifier: "UTC") ?? .current),
      visible: nil, preferredFolder: nil, session: try newsSession.ulid(), limit: 50,
      cursor: nil, includesExternalSessions: false)
    let page = try await index.search(request, shownSessions: [newsSession])
    return page.sessions.flatMap(\.hits)
  }

  /// The wire id of a tool call.
  private static func toolEntry(_ id: String) -> String {
    // A tool call always has its wire id, so its text form is never `nil`.
    SessionEntry.ID.toolCall(ToolCallId(rawValue: id)).searchHitID ?? ""
  }

  // MARK: - Tests

  /// No snippet holds a raw form of JSON or Markdown or a whole URL, and each snippet that
  /// holds the word of the query marks it. With an embedder, a chunk can match by its meaning
  /// only (the registry keeps no gate on the words, ^zjbkcwk): its snippet holds no word of the
  /// query, thus it has no mark. Whether the embeddings are ready at the search is a matter of
  /// time, so the test asks for a mark only where the word is.
  @Test(arguments: TranscriptSearchTests.Embedder.allCases) func snippetsHoldNoRawForms(
    embedder: TranscriptSearchTests.Embedder
  ) async throws {
    let index = try await Self.makeIndex(label: "raw", embedder: embedder)

    let hits = try await Self.hits(of: Self.quillonWord, in: index)

    #expect(!hits.isEmpty)
    for hit in hits {
      for form in Self.rawForms {
        #expect(!hit.snippet.contains(form), "snippet \(hit.snippet) holds \(form)")
      }
      if hit.snippet.localizedCaseInsensitiveContains(Self.quillonWord) {
        #expect(!hit.ranges.isEmpty, "snippet \(hit.snippet) has no matched word")
      }
    }
  }

  /// The snippets show the readable text: the string values of the JSON, the plain text of the
  /// Markdown, and the host of a URL.
  @Test func snippetsShowTheReadableText() async throws {
    let index = try await Self.makeIndex(label: "readable", embedder: .none)

    let hits = try await Self.hits(of: Self.quillonWord, in: index)
    let snippets = Dictionary(hits.map { ($0.entryID, $0.snippet) }, uniquingKeysWith: { a, _ in a })

    #expect(snippets[Self.toolEntry(Self.searchCall)]?.contains("Quillon joins Harbor Affairs") == true)
    #expect(snippets[Self.toolEntry(Self.searchCall)]?.contains("news.example.com") == true)
    #expect(
      snippets[Self.toolEntry(Self.fetchCall)]?.contains("Quillon has ties to the shipbuilder")
        == true)
    #expect(snippets[Self.toolEntry(Self.fetchCall)]?.contains("www.example.org") == true)
    #expect(
      snippets["agent:a1"] == "Growth was 12.7% for Quillon, see the report.")
  }

  /// A snippet of a tool call holds its title one time at most.
  @Test func aToolSnippetHoldsItsTitleOneTime() async throws {
    let index = try await Self.makeIndex(label: "title", embedder: .none)

    let hits = try await Self.hits(of: Self.quillonWord, in: index)
    let searchHit = hits.first { $0.entryID == Self.toolEntry(Self.searchCall) }

    #expect(searchHit?.snippet.components(separatedBy: "webSearch").count == 2)
  }

  /// No hit has a snippet that is only the title of a tool call: a tool call whose output has no
  /// readable text gives no hit, also for a query of its title.
  @Test(arguments: TranscriptSearchTests.Embedder.allCases) func noSnippetIsOnlyATitle(
    embedder: TranscriptSearchTests.Embedder
  ) async throws {
    let index = try await Self.makeIndex(label: "only-title", embedder: embedder)

    for query in [Self.quillonWord, Self.runTitle, "exitCode"] {
      let hits = try await Self.hits(of: query, in: index)
      #expect(!hits.contains { $0.snippet == Self.runTitle }, "query \(query)")
      #expect(!hits.contains { $0.entryID == Self.toolEntry(Self.runCall) }, "query \(query)")
    }
  }

  /// A JSON key does not match a query: the readable text holds no key. With no embedder, a key
  /// gives no hit. With an embedder, the cosine signal can find a text with a word of the same
  /// meaning, but its hit has no matched word and its snippet does not hold the key.
  @Test(arguments: TranscriptSearchTests.Embedder.allCases) func aJSONKeyDoesNotMatch(
    embedder: TranscriptSearchTests.Embedder
  ) async throws {
    let index = try await Self.makeIndex(label: "key", embedder: embedder)

    for key in ["url", "title"] {
      let hits = try await Self.hits(of: key, in: index)
      switch embedder {
      case .none:
        #expect(hits.isEmpty, "key \(key)")
      case .wordBuckets:
        for hit in hits {
          #expect(hit.ranges.isEmpty && hit.terms.isEmpty, "key \(key) matches in \(hit.snippet)")
          #expect(
            !Set(hit.snippet.lowercased().split { !$0.isLetter }.map(String.init)).contains(key),
            "snippet \(hit.snippet) holds \(key)")
        }
      }
    }
  }

  /// A word in a value of a long JSON output that the chunker cut finds that tool call first,
  /// with a readable snippet.
  @Test(arguments: TranscriptSearchTests.Embedder.allCases) func theRankingFindsTheRightEntry(
    embedder: TranscriptSearchTests.Embedder
  ) async throws {
    let index = try await Self.makeIndex(label: "rank", embedder: embedder)

    let hits = try await Self.hits(of: Self.rareWord, in: index)

    #expect(hits.first?.entryID == Self.toolEntry(Self.longCall))
    #expect(hits.first?.snippet.contains("Item number 39 about \(Self.rareWord)") == true)
    #expect(hits.first?.terms == [Self.rareWord])
  }

  /// The readable chunk of a long JSON output holds no JSON. The chunker gives one chunk for each
  /// message and cuts nothing, and each readable chunk keeps the id and the number of its chunk.
  @Test func theReadableChunkOfALongOutputHoldsNoJSON() throws {
    let raw = try Self.chunks()
    let readable = TranscriptReadableChunks.readable(raw)
    let longEntry = SessionEntry.ID.toolCall(ToolCallId(rawValue: Self.longCall))

    #expect(raw.filter { $0.entries.contains { $0.id == longEntry } }.count == 1)
    let rawKeys = Set(raw.map { "\($0.id)/\($0.number)" })
    #expect(readable.allSatisfy { rawKeys.contains("\($0.id)/\($0.number)") })
    for chunk in readable {
      #expect(!chunk.text.contains(#"{""#), "chunk \(chunk.text) holds JSON")
      #expect(!chunk.text.contains(#"\/"#), "chunk \(chunk.text) holds an escape")
    }
    let longText = readable.filter { $0.entries.contains { $0.id == longEntry } }.map(\.text)
      .joined(separator: "\n")
    #expect(longText.hasPrefix("listItems\nItem number 0 about boats\nexample.com"))
    #expect(longText.contains("Item number 39 about \(Self.rareWord)"))
  }
}

import Foundation
import FoundationModels
import Synchronization
import FoundationModelsHooks
import FoundationModelsRouter
import Tracing

// MARK: - The deterministic model path (cli-plan.md §9)
//
// A router over models that download nothing, fetch no metadata, and
// generate nothing but the prompt itself. Two callers build on it:
//
// - The test support's stub agent and stub profile factories, so every
//   unit suite resolves a profile without MLX, without a download, and
//   without the network.
// - The test-only `acp-agent-stub` binary, so a spawned agent answers
//   deterministically across a real process boundary.
//   The scripted model of the test support is in-process only, and a
//   real small model's sampling is not reproducible, so the product
//   carries this path itself.
//
// The shape follows Multitool's own `StubRouterFixtures.swift`:
//
//   StubModelLoader (ModelLoader) -> EchoLLMContainer (LoadedLLMContainer)
//     -> EchoSessionBackend (LanguageModelSessionBackend)
//
// **The container writes all four session factories on purpose.** The public
// default of `makeSession(instructions:tools:)` DROPS `tools` and forwards to
// `makeSession(instructions:)`. A container that writes only the two required
// factories gets a backend with an empty tool list, and a fixture over it
// passes while measuring nothing.

/// A session backend that answers each prompt with the prompt itself.
///
/// The echo answer keeps the backend honest for a call without a model
/// and without a download: the text is real, and it is the same on every
/// run.
///
/// The backend keeps a transcript: one `.prompt` entry and one `.response`
/// entry for each answer. The Router records its journal from the
/// transcript of the backend, so each echo answer is a turn of the journal,
/// and the `.response` entry ends the agent message of the answer. A
/// backend with no transcript gave a journal with no turn: a fork cut on a
/// turn was refused, and two answers shared one agent message (bug
/// ^campexj).
///
/// A class, not a struct, because `LanguageModelSessionBackend` requires
/// `AnyObject`. A `Mutex` keeps the transcript, so the `Sendable`
/// conformance is compiler-checked — no `@unchecked` assertion is needed.
public final class EchoSessionBackend: LanguageModelSessionBackend {
  /// The transcript entries of the backend, under the lock.
  private let entries: Mutex<[Transcript.Entry]>

  /// Creates a backend that echoes every prompt.
  ///
  /// - Parameter entries: The transcript to start from: empty for a new
  ///   session, or the transcript of a restore or of a fork.
  public init(entries: [Transcript.Entry] = []) {
    self.entries = Mutex(entries)
  }

  /// Answers with the prompt itself.
  ///
  /// - Parameters:
  ///   - prompt: The text to echo.
  ///   - maxTokens: The token ceiling, which the echo ignores.
  /// - Returns: `prompt`.
  public func respond(to prompt: String, maxTokens: Int?) async throws -> String {
    record(answering: prompt)
    return prompt
  }

  /// Answers with the prompt itself. The echo has no sampler, so the grammar
  /// does not restrict the answer.
  ///
  /// - Parameters:
  ///   - prompt: The text to echo.
  ///   - grammar: The grammar of the answer, which the echo ignores.
  ///   - maxTokens: The token ceiling, which the echo ignores.
  /// - Returns: `prompt`.
  public func respond(
    to prompt: String, following grammar: Grammar, maxTokens: Int?
  ) async throws -> String {
    try await respond(to: prompt, maxTokens: maxTokens)
  }

  /// Streams the prompt itself as one chunk.
  ///
  /// - Parameters:
  ///   - prompt: The text to echo.
  ///   - maxTokens: The token ceiling, which the echo ignores.
  /// - Returns: A stream with one chunk, `prompt`, and then its end.
  public func streamResponse(to prompt: String, maxTokens: Int?) -> AsyncThrowingStream<
    String, Error
  > {
    AsyncThrowingStream { continuation in
      record(answering: prompt)
      continuation.yield(prompt)
      continuation.finish()
    }
  }

  /// Makes a fork of the session: a new backend with a copy of the
  /// transcript.
  ///
  /// - Returns: A new echo backend.
  public func makeFork() -> any LanguageModelSessionBackend {
    EchoSessionBackend(entries: transcriptEntries())
  }

  /// The transcript entries of the backend.
  ///
  /// - Returns: The entries, in order.
  public func transcriptEntries() -> [Transcript.Entry] {
    entries.withLock { $0 }
  }

  /// Appends the entries of one answer: the prompt, and the echo of it as
  /// the response.
  ///
  /// - Parameter prompt: The prompt, which is also the answer.
  private func record(answering prompt: String) {
    let segments: [Transcript.Segment] = [.text(Transcript.TextSegment(content: prompt))]
    entries.withLock { entries in
      entries.append(.prompt(Transcript.Prompt(segments: segments)))
      entries.append(.response(Transcript.Response(segments: segments)))
    }
  }

  /// The token counts of the last answer.
  ///
  /// - Returns: One input token and one output token, a fixed pair.
  public func usageTokenCounts() -> (input: Int, output: Int)? {
    (1, 1)
  }
}

/// The ``TokenCounter`` of a model that has no tokenizer: one token per
/// `Character` of the text that the model reads.
///
/// Router asks each loaded container for a counter, and it counts every
/// transcript, summary and tool output with it before a model call. The stub
/// models and the scripted test models have no tokenizer, so this counter
/// states its rule instead. The rule is the one of Router's own
/// `CharacterTokenCounter`: a transcript counts the text of the
/// instructions, the prompts and the responses, the name and the arguments of
/// each tool call, and the text and the structure of each tool output. A
/// reasoning entry is not replayed to the model, so it counts nothing.
public struct CharacterCountTokenCounter: TokenCounter {
  /// Creates the counter.
  public init() {}

  /// The number of `Character`s in `text`.
  ///
  /// - Parameter text: The text to count.
  /// - Returns: The count.
  public func count(_ text: String) -> Int {
    text.count
  }

  /// The number of `Character`s in the content of each entry of
  /// `transcript` that the model reads.
  ///
  /// - Parameter transcript: The transcript to count.
  /// - Returns: The count.
  public func count(_ transcript: Transcript) throws -> Int {
    transcript.reduce(0) { $0 + Self.content(of: $1).count }
  }

  /// The first `limit` `Character`s of `text`.
  ///
  /// - Parameters:
  ///   - text: The text to cut.
  ///   - limit: The number of tokens to keep.
  /// - Returns: The prefix, or the empty string for a limit of zero or below.
  public func prefix(of text: String, tokens limit: Int) -> String {
    guard limit > 0 else { return "" }
    return String(text.prefix(limit))
  }

  /// The text that the model reads of `entry`.
  ///
  /// - Parameter entry: The entry to read.
  /// - Returns: The content, or the empty string for an entry that the
  ///   model does not read again.
  static func content(of entry: Transcript.Entry) -> String {
    switch entry {
    case .instructions(let instructions):
      return text(of: instructions.segments)
    case .prompt(let prompt):
      return text(of: prompt.segments)
    case .response(let response):
      return text(of: response.segments)
    case .toolCalls(let calls):
      return calls.map { $0.toolName + $0.arguments.jsonString }.joined()
    case .toolOutput(let output):
      return output.segments.map { segment -> String in
        if case .text(let text) = segment { return text.content }
        if case .structure(let structure) = segment { return structure.content.jsonString }
        return ""
      }.joined()
    case .reasoning, .data:
      return ""
    @unknown default:
      return ""
    }
  }

  /// The `.text` content of `segments`. A `.structure` segment of an
  /// instructions, prompt or response entry is not read, so it counts
  /// nothing.
  ///
  /// - Parameter segments: The segments to read.
  /// - Returns: The joined text.
  private static func text(of segments: [Transcript.Segment]) -> String {
    segments.map { segment -> String in
      if case .text(let text) = segment { return text.content }
      return ""
    }.joined()
  }
}

/// A resident model that hands every session an ``EchoSessionBackend``.
///
/// All four factories are written out. See the file comment: the public
/// default of `makeSession(instructions:tools:)` drops `tools`.
public struct EchoLLMContainer: LoadedLLMContainer {
  /// The counter of a model with no tokenizer: one token per character.
  public var tokenCounter: any TokenCounter { CharacterCountTokenCounter() }

  /// Creates a container that vends ``EchoSessionBackend``.
  public init() {}

  /// Makes a session backend that echoes.
  ///
  /// - Parameter instructions: The instructions, which the echo ignores.
  /// - Returns: A new echo backend.
  public func makeSession(instructions: String?) -> any LanguageModelSessionBackend {
    EchoSessionBackend()
  }

  /// Makes a session backend that echoes.
  ///
  /// - Parameters:
  ///   - instructions: The instructions, which the echo ignores.
  ///   - tools: The tools, which the echo never calls.
  /// - Returns: A new echo backend.
  public func makeSession(
    instructions: String?, tools: [any Tool]
  ) -> any LanguageModelSessionBackend {
    EchoSessionBackend()
  }

  /// Makes a session backend that echoes, over a restored transcript.
  ///
  /// - Parameter transcript: The transcript to restore.
  /// - Returns: A new echo backend with the entries of `transcript`.
  public func makeSession(transcript: Transcript) -> any LanguageModelSessionBackend {
    EchoSessionBackend(entries: Array(transcript))
  }

  /// Makes a session backend that echoes, over a restored transcript.
  ///
  /// - Parameters:
  ///   - transcript: The transcript to restore.
  ///   - tools: The tools, which the echo never calls.
  /// - Returns: A new echo backend with the entries of `transcript`.
  public func makeSession(
    transcript: Transcript, tools: [any Tool]
  ) -> any LanguageModelSessionBackend {
    makeSession(transcript: transcript)
  }
}

/// An embedding model that answers a constant vector.
///
/// Public, like ``EchoLLMContainer``, so the test support wraps it: a
/// recording container forwards each embed here and keeps the texts.
public struct StubEmbeddingContainer: LoadedEmbeddingContainer {
  /// Creates an embedding container that answers a constant vector.
  public init() {}

  /// The one dimension count every stub vector has.
  private static let stubDimension = 8

  /// The one value every component of every stub vector has.
  private static let stubComponent: Float = 0.5

  /// The number of components in each stub vector.
  public let dimension = StubEmbeddingContainer.stubDimension

  /// Embeds each text as the same constant vector.
  ///
  /// - Parameter texts: The texts to embed.
  /// - Returns: One vector for each text, in order.
  public func embed(texts: [String]) async throws -> [[Float]] {
    texts.map { _ in
      [Float](repeating: Self.stubComponent, count: Self.stubDimension)
    }
  }

  /// The most tokens of one text that the stub reads: the window that ``StubMetadata`` states.
  ///
  /// A real embedder tells its limit, and the registry cuts a longer text into parts. An
  /// embedder that tells no limit makes the transcript search write the warning
  /// `embeddingTokenLimitUnknown` to stderr, and a stub agent must keep its stderr empty.
  ///
  /// - Returns: The limit.
  public func tokenLimit() async throws -> Int? {
    StubMetadata.window
  }

  /// The token count of each text, with the counter of the stub chat model: one token for each
  /// character.
  ///
  /// - Parameter texts: The texts.
  /// - Returns: One count for each text, in order.
  public func tokenCounts(of texts: [String]) async throws -> [Int] {
    let counter = CharacterCountTokenCounter()
    return texts.map { counter.count($0) }
  }
}

/// A loader that downloads nothing and loads the stub containers.
public struct StubModelLoader: ModelLoader {
  /// The one-byte progress a stub load reports, so a progress consumer
  /// observes a complete download.
  private static let completeProgress = DownloadProgress(bytesDownloaded: 1, bytesTotal: 1)

  /// The factory for the LLM container each load vends, given the slot
  /// being loaded. The default vends ``EchoLLMContainer`` for every
  /// slot; a recording test injects a container whose backend
  /// accumulates transcript entries, and a config-options test injects
  /// per-slot containers so the text of a prompt names the slot that
  /// generated it.
  public var makeLLMContainer: @Sendable (ModelSlot) -> any LoadedLLMContainer

  /// The factory for the embedding container each embedder load vends,
  /// given the slot being loaded. The default vends
  /// ``StubEmbeddingContainer`` for every slot; a discovery test injects
  /// a recording container, so it reads which texts the mounted
  /// `searchTools` gave the profile's embedder.
  public var makeEmbeddingContainer: @Sendable (ModelSlot) -> any LoadedEmbeddingContainer

  /// Creates a loader over ``makeLLMContainer`` and
  /// ``makeEmbeddingContainer``.
  ///
  /// - Parameters:
  ///   - makeLLMContainer: The container factory each LLM load vends
  ///     through. The default vends ``EchoLLMContainer`` for every slot.
  ///   - makeEmbeddingContainer: The container factory each embedder
  ///     load vends through. The default vends ``StubEmbeddingContainer``
  ///     for every slot.
  public init(
    makeLLMContainer: @escaping @Sendable (ModelSlot) -> any LoadedLLMContainer = { _ in
      EchoLLMContainer()
    },
    makeEmbeddingContainer: @escaping @Sendable (ModelSlot) -> any LoadedEmbeddingContainer = { _ in
      StubEmbeddingContainer()
    }
  ) {
    self.makeLLMContainer = makeLLMContainer
    self.makeEmbeddingContainer = makeEmbeddingContainer
  }

  /// Loads the LLM container of a slot. It downloads nothing.
  ///
  /// - Parameters:
  ///   - ref: The model reference, which the stub ignores.
  ///   - slot: The slot being loaded.
  ///   - context: The context size, which the stub ignores.
  ///   - kvCache: The KV-cache quantization of the profile, which the stub
  ///     ignores.
  ///   - reporting: The receiver of the progress. It gets one complete report.
  /// - Returns: The container that ``makeLLMContainer`` makes for `slot`.
  public func loadLLM(
    ref: ModelRef,
    slot: ModelSlot,
    context: Int,
    kvCache: KVCacheQuantization?,
    reporting: @escaping @Sendable (DownloadProgress) -> Void
  ) async throws -> any LoadedLLMContainer {
    reporting(Self.completeProgress)
    return makeLLMContainer(slot)
  }

  /// Loads the embedding container of a slot. It downloads nothing.
  ///
  /// - Parameters:
  ///   - ref: The model reference, which the stub ignores.
  ///   - slot: The slot being loaded.
  ///   - reporting: The receiver of the progress. It gets one complete report.
  /// - Returns: The container that ``makeEmbeddingContainer`` makes for `slot`.
  public func loadEmbedder(
    ref: ModelRef,
    slot: ModelSlot,
    reporting: @escaping @Sendable (DownloadProgress) -> Void
  ) async throws -> any LoadedEmbeddingContainer {
    reporting(Self.completeProgress)
    return makeEmbeddingContainer(slot)
  }

  /// Warms a loaded container. The stub containers need no warm-up.
  ///
  /// - Parameter container: The container to warm.
  public func preload(container: any LoadedModelContainer) async throws {}
}

/// A machine large enough that slot fitting never becomes a variable.
struct StubMachine: MachineProbe {
  let chip = "Apple Stub"
  let totalRAM: Int64 = 64 << 30
  let recommendedMaxWorkingSetSize: Int64 = 48 << 30
}

/// Metadata for a model small enough to fit ``StubMachine`` trivially.
///
/// The numbers match Multitool's stub fixture, which measured them as
/// sufficient for the sizing pass.
struct StubMetadata: MetadataSource {
  /// The decision type that the GGUF header of each stub GGUF file states (`<arch>.decision.type`),
  /// or `nil` (the default) for no decision type. A test of a caller that reads the state cap of
  /// the decision slot (`RoutedDecider.maximumStateTokens`) gives the type whose cap it needs:
  /// Router gives 32,000 for `h2o-lightning`, and 0 for `lfm2-d1-omni`.
  var decisionType: String?

  /// The context window the stub model reports, in tokens.
  ///
  /// Router sizes a session from the window that the model's own metadata
  /// states, and a profile that names no context takes it from there. The
  /// stub model has no real metadata, thus it states one.
  ///
  /// It is 131,072, because the stub counter counts one token per
  /// character (``CharacterCountTokenCounter``), about four times the count
  /// of a real tokenizer. So 131,072 characters give the stub the room of a
  /// real model with a window of 32,768 tokens: 4 x 32,768.
  ///
  /// A smaller window measures the stub, not the product. At 8,192 a
  /// scripted tool prompt of about 7,800 characters filled the whole
  /// context, and Router's overflow recovery ran the submission a second
  /// time (measured on 2026-09-23 in the streamed shell proof of
  /// `TierTwoTests`). At 32,768 the fixed text of a session of an app with
  /// its tools, about 29,000 characters, was over the compaction trigger
  /// before the first tool result, and no compaction had room for a summary
  /// (measured on 2026-12-16 in the UI tests of TestudoApp).
  static let window = 131_072

  /// The bytes of each file the stub tree lists.
  static let fileBytes = 10_000_000

  /// The safetensors file at the root of each stub repository. It makes the
  /// root of each repository an MLX model, whatever GGUF file the tree
  /// lists beside it.
  private static let weightsPath = "model.safetensors"

  /// The GGUF files the stub tree lists: the files of Router's default
  /// decision candidates.
  ///
  /// Router sizes a reference that names a file of its repository from the
  /// GGUF header of that file, and it finds the file in the tree. The
  /// default decision model is such a file, and the decision slot has no
  /// fallback, so a stub tree without it resolves no default profile. A
  /// GGUF file that another profile names is not in the tree, and that
  /// profile does not resolve on the stub path.
  private static let ggufPaths = ProfileDefinition.defaultDecisionCandidates.compactMap(\.path)

  func fetchRawMetadata(repo: String, revision: String?) async throws -> RawRepoMetadata {
    let entries = ([Self.weightsPath] + Self.ggufPaths).map { path in
      #"{"type":"file","path":"\#(path)","size":\#(Self.fileBytes)}"#
    }
    return RawRepoMetadata(
      configJSON: Data(
        """
        {"num_hidden_layers":2,"num_attention_heads":8,\
        "num_key_value_heads":2,"head_dim":16,"hidden_size":128,\
        "max_position_embeddings":\(Self.window)}
        """.utf8),
      treeJSON: Data("[\(entries.joined(separator: ","))]".utf8))
  }

  /// Gives the bytes of a stub GGUF file: the header of ``StubGGUFHeader``,
  /// whatever the repository. Each other file is not in the stub tree.
  ///
  /// - Parameters:
  ///   - repo: The repository id. The stub ignores it.
  ///   - revision: The revision. The stub ignores it.
  ///   - path: The path of the file in the repository.
  ///   - range: The byte offsets to read.
  /// - Returns: The bytes of the range, fewer at the end of the header.
  /// - Throws: ``StubMetadataError/noSuchFile(_:)`` for a path that is not
  ///   a GGUF file of the stub tree.
  func fetchFileBytes(
    repo: String, revision: String?, path: String, range: Range<Int>
  ) async throws -> Data {
    guard Self.ggufPaths.contains(path) else {
      throw StubMetadataError.noSuchFile(path)
    }
    let header = StubGGUFHeader.bytes(decisionType: decisionType)
    let clamped = range.clamped(to: 0..<header.count)
    return header.subdata(in: clamped)
  }
}

/// The failure of a read of ``StubMetadata``.
enum StubMetadataError: Error, Equatable {
  /// The stub tree has no such file.
  case noSuchFile(String)
}

/// The GGUF header of each stub GGUF file: version 3, no tensor, and the
/// metadata of the stub architecture, which matches the `config.json` of
/// ``StubMetadata``.
enum StubGGUFHeader {
  /// The architecture of the stub model.
  private static let architecture = "stub"

  /// The GGUF version of the header.
  private static let version: UInt32 = 3

  /// The `gguf_type` of a string value.
  private static let stringType: UInt32 = 8

  /// The `gguf_type` of an unsigned 32-bit value.
  private static let unsignedType: UInt32 = 4

  /// The unsigned values of the metadata, by the key after the
  /// architecture prefix.
  private static let unsignedValues: [(key: String, value: UInt32)] = [
    ("context_length", UInt32(StubMetadata.window)),
    ("block_count", 2),
    ("embedding_length", 128),
    ("attention.head_count", 8),
    ("attention.head_count_kv", 2),
    ("attention.key_length", 16),
    ("attention.value_length", 16),
  ]

  /// The bytes of the header.
  ///
  /// - Parameter decisionType: The `<arch>.decision.type` text of the header, for example
  ///   `h2o-lightning`, or `nil` (the default) for a header with no decision type.
  /// - Returns: The bytes.
  static func bytes(decisionType: String? = nil) -> Data {
    var data = Data("GGUF".utf8)
    append(version, to: &data)
    append(UInt64(0), to: &data)
    append(UInt64(unsignedValues.count + 1 + (decisionType == nil ? 0 : 1)), to: &data)
    append(string: "general.architecture", to: &data)
    append(stringType, to: &data)
    append(string: architecture, to: &data)
    for entry in unsignedValues {
      append(string: "\(architecture).\(entry.key)", to: &data)
      append(unsignedType, to: &data)
      append(entry.value, to: &data)
    }
    if let decisionType {
      append(string: "\(architecture).decision.type", to: &data)
      append(stringType, to: &data)
      append(string: decisionType, to: &data)
    }
    return data
  }

  /// Appends one little-endian integer.
  ///
  /// - Parameters:
  ///   - value: The integer.
  ///   - data: The bytes to append to.
  private static func append<Value: FixedWidthInteger>(_ value: Value, to data: inout Data) {
    withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
  }

  /// Appends one GGUF string: its byte count, then its UTF-8 bytes.
  ///
  /// - Parameters:
  ///   - string: The string.
  ///   - data: The bytes to append to.
  private static func append(string: String, to data: inout Data) {
    let utf8 = Data(string.utf8)
    append(UInt64(utf8.count), to: &data)
    data.append(utf8)
  }
}

/// The router factory of the deterministic model path.
public enum EchoModel {
  /// Makes a router over the stub components: a large machine, tiny
  /// metadata, and a loader that downloads nothing. Every profile it
  /// resolves is resident at once, and every session it opens answers
  /// through the loader's containers — ``EchoLLMContainer`` by default.
  /// The router watches the inbox folders of its sessions with the one
  /// folder watcher of the process (``HostFolderWatcher/shared``), as the
  /// live router does.
  ///
  /// Each call also makes its own `ModelPool`, and that is what keeps the
  /// answer the caller's own. A pool holds one resident container for each
  /// model identity, and the FIRST loader to reach a key wins it: a later
  /// router that names the same key gets the container the first loader
  /// made, whatever its own loader would have made. Every stub router names
  /// the same tiny model, so one shared pool would give every router the
  /// container of whichever router ran first, and a scripted caller would
  /// then read another caller's script. A pool of its own gives each router
  /// the containers of its own loader.
  ///
  /// - Parameters:
  ///   - cacheDirectory: Where the router caches. A fresh temporary
  ///     directory per call keeps runs of one suite apart.
  ///   - recordingsDirectory: The durable transcripts root, or `nil` (the
  ///     default) to record nothing.
  ///   - loader: The loader the router loads through.
  ///   - tracer: The tracer that each session of the router opens its
  ///     spans through, or `nil` (the default) to read
  ///     `InstrumentationSystem.tracer` at call time. The work of a Router
  ///     session runs in a detached task, which does not get a task-local
  ///     tracer, so a test that captures the Router spans gives its tracer
  ///     here.
  ///   - hooks: The hooks of the router, or `nil` (the default) for no
  ///     hooks. An agent gives the ``AgentHooks/routerSetup`` of its
  ///     ``AgentHooks``.
  ///   - toolOutputFolder: The function that gives the folder of each session for the large
  ///     outputs of its tools, or `nil` (the default) for no folder. An agent gives
  ///     ``AgentHome/toolOutputFolder``.
  /// - Returns: The router to resolve against.
  public static func makeRouter(
    cacheDirectory: URL,
    recordingsDirectory: URL? = nil,
    loader: any ModelLoader = StubModelLoader(),
    tracer: (any Tracer)? = nil,
    hooks: RouterHookSetup? = nil,
    toolOutputFolder: Router.ToolOutputFolder? = nil
  ) -> Router {
    Router(
      cacheDir: cacheDirectory,
      recordingsDir: recordingsDirectory,
      tracer: tracer,
      probe: StubMachine(),
      metadataSource: StubMetadata(),
      loader: loader,
      pool: ModelPool(),
      hooks: hooks,
      toolOutputFolder: toolOutputFolder,
      folderWatcher: HostFolderWatcher.shared
    )
  }
}

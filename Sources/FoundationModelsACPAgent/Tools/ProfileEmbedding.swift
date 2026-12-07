import FoundationModelsExtras
import FoundationModelsRouter

/// Presents a Router embedding handle as the `PooledEmbedding` that the
/// code context package and the Multitool searchers embed with.
///
/// The type forwards each member of `PooledEmbedding` to the handle and adds
/// nothing: no batching and no error mapping. A wrapper, and not a
/// conformance of the Router type: an extension that conforms a type of one
/// package to a protocol of another package is a retroactive conformance,
/// which a later release of either package can break.
///
/// The type forwards the `embeddingIdentity` of the handle, thus the
/// Multitool search index cache knows that two values over one handle are the
/// same embedder. Each session makes a new value of this type, and a struct
/// has no identity of its own. Without the identity, each session embeds the
/// whole tool catalog again.
struct ProfileEmbedding: PooledEmbedding {
  /// The Router handle every embed travels to.
  private let embedder: RoutedEmbedder

  /// Makes the presentation over one Router embedding handle.
  ///
  /// - Parameter embedder: The resolved, resident handle to present.
  init(embedder: RoutedEmbedder) {
    self.embedder = embedder
  }

  /// The identity of the handle: two values over one handle have equal
  /// identities. The read loads no model.
  var embeddingIdentity: EmbeddingIdentity? {
    embedder.embeddingIdentity
  }

  /// Embeds each text through the Router handle.
  ///
  /// - Parameter texts: The texts to embed.
  /// - Returns: One vector for each text, in the order of `texts`.
  /// - Throws: What the handle throws.
  func embed(texts: [String]) async throws -> [[Float]] {
    try await embedder.embed(texts: texts)
  }

  /// The most tokens of one text that the model of the handle reads.
  ///
  /// - Returns: The limit, or `nil` when the handle does not know it.
  /// - Throws: What the handle throws.
  func tokenLimit() async throws -> Int? {
    try await embedder.tokenLimit()
  }

  /// The token count of each text, as the handle makes the tokens.
  ///
  /// - Parameter texts: The texts.
  /// - Returns: One count for each text, or an empty array when the handle
  ///   cannot count.
  /// - Throws: What the handle throws.
  func tokenCounts(of texts: [String]) async throws -> [Int] {
    try await embedder.tokenCounts(of: texts)
  }
}

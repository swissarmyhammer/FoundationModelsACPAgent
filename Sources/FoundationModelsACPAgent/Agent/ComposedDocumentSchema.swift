import FoundationModelsExtras
import FoundationModelsMultitool
import Synchronization

/// The composed endpoint of the groups of one registry, for the check of a
/// document of the model tool `graphql` and of `tools.graphql` before
/// Multitool runs it (``GateReadableDocument``). The check reads its schema
/// and its name rules, and runs no document on it.
///
/// Multitool does not give the endpoint of its own `graphql` tool, so the
/// agent composes the same groups. The check of the calls inside a snippet is
/// made before the registry, so this box gets the endpoint after the build.
final class ComposedDocumentSchema: Sendable {
  /// The composed endpoint, or `nil` before the build, for a registry with no
  /// group, and for groups that do not compose: then the `graphql` tool runs
  /// no document.
  private let composed = Mutex<ComposedGraphQLEndpoint?>(nil)

  /// The composed endpoint, or `nil`.
  var endpoint: (any GraphQLEndpoint)? {
    composed.withLock { $0 }
  }

  /// Composes the groups of the registry.
  ///
  /// - Parameter groups: The groups.
  func compose(_ groups: [GraphQLCatalogGroup]) {
    guard !groups.isEmpty else {
      return
    }
    do {
      let endpoint = try ComposedGraphQLEndpoint(groups: groups)
      composed.withLock { $0 = endpoint }
    } catch {
      ACPAgentTelemetry.logger(.agentsComposition).error(
        "The groups of the registry do not compose one schema, so the graphql tool runs no document.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
    }
  }
}

import FoundationModelsExtras
import FoundationModelsMultitool

@testable import FoundationModelsACPAgent

// The package endpoints behind the groups of `sah`, for the tests that read one endpoint of a
// package by its name. The agent itself reaches a package only through its group.

extension SessionSurface {
  /// The GraphQL endpoint of each top-level tool of the session, then of each group of the
  /// registry of its root `runCode`, one for each name: the first one.
  var graphQLEndpoints: [any GraphQLEndpoint] {
    let all =
      tools.flatMap { tool in (tool as? any GraphQLEndpointTool)?.graphQLEndpoints ?? [] }
      + registryGraphQLGroups.map { $0.endpoint(nil) }
    var names: Set<String> = []
    return all.filter { names.insert($0.name).inserted }
  }
}

extension RoutedACPAgent {
  /// The endpoint of each group of the agent itself (``RoutedACPAgent/agentGraphQLGroups``).
  nonisolated var agentGraphQLEndpoints: [any GraphQLEndpoint] {
    get throws { try agentGraphQLGroups.map { $0.endpoint(nil) } }
  }
}

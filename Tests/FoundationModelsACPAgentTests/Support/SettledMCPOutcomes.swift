import FoundationModelsACP
import Testing

@testable import FoundationModelsACPAgent

extension RoutedACPAgent {
  /// Waits until no MCP server of a session connects, and gives the outcomes of its servers. A
  /// session starts at once and its servers connect in the background, so a test that reads the
  /// final outcomes waits here first. The wait is an event of the connects, not a clock.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The outcome of each server, in mount order.
  /// - Throws: A failed requirement when the session is not open, and `CancellationError` when
  ///   the test is cancelled.
  func settledMCPOutcomes(of sessionId: SessionId) async throws -> [MCPComposition.ServerOutcome] {
    let surface = try #require(sessions[sessionId]?.surface)
    try await surface.waitForMCPServers()
    return surface.mcpServerOutcomes
  }
}

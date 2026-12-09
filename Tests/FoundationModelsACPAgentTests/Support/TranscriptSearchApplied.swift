@testable import FoundationModelsACPAgent

extension ComposedAgent {
  /// Returns when the transcript search index of the server applied each change that it got
  /// before this call (``TranscriptSearchUpdates/waitUntilApplied()``). After the turn end of a
  /// prompt (``ComposedAgent/turnEnds()``), the index got the history of that prompt, so the call
  /// returns when the index applied it. The call always returns, and it indexes nothing itself.
  ///
  /// A suite that reads the index through the public surface only waits here. This file has the
  /// `@testable` import, so that suite does not need it.
  func waitUntilTheSearchIndexApplied() async {
    await agent.transcriptSearchUpdates.waitUntilApplied()
  }
}

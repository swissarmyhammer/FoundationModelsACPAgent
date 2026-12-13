import FoundationModelsExtras
import Testing

extension ManualRunClock {
  /// What a reader needs to know about the settle wait when a sleeper does not come.
  static let settleWaitNote =
    "A run that waits on an open question ends its settle wait at once, so no sleeper registers "
    + "on the clock for a script that asks a question: wait for the question and its "
    + "requires_action update, not for a sleeper. Only a run that waits on a tool that asks no "
    + "question sleeps on the clock."

  /// Waits until at least `count` waits sleep on the clock, with ``TestWait/deadline``. A sleeper
  /// that does not come fails the test with a message that names the count wanted and the count
  /// seen, and says what the settle wait does for a script that asks a question.
  ///
  /// - Parameters:
  ///   - count: The number of sleepers wanted.
  ///   - sourceLocation: The line the failure is reported at.
  public func waitForSleepersWithDeadline(
    atLeast count: Int,
    sourceLocation: SourceLocation = SourceLocation(
      fileID: #fileID, filePath: #filePath, line: #line, column: #column)
  ) async {
    await TestWait.guarding(
      "\(count) sleeper(s) on the ManualRunClock",
      seen: { "\(self.sleeperCount) sleeper(s) seen. " + Self.settleWaitNote },
      sourceLocation: sourceLocation
    ) {
      await self.waitForSleepers(atLeast: count)
    }
  }
}

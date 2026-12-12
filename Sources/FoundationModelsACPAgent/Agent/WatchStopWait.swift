@_spi(Testing) import FoundationModelsSkills

extension RoutedACPAgent {
  /// Waits until each watch of the skills registry of each session of this agent stopped, also a
  /// watch whose start was in progress at its stop (Skills `waitForWatchStops()`; card
  /// `^6bxzhhx`).
  ///
  /// It is for the end of a test only: the check that no folder of the test stays watched calls
  /// it after the sessions closed. The shutdown of a session does not call it: it awaits
  /// `stopWatching()`, and a watch whose start is in progress stops itself when its start ends,
  /// because a start can wait behind the system with no time limit.
  @_spi(Testing) public func waitForWatchStops() async {
    for entry in sessions.values where entry.ownsSurface {
      await entry.surface.agents?.environment.skills.waitForWatchStops()
    }
  }
}

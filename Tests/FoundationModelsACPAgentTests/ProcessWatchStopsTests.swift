import Foundation
import FoundationModelsACPAgentTestSupport
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The stops of the watches of the process at its end (card ^30w4z4s): the code contexts stop
/// first, then the profile watch and the rule watch, and the host folder watches stop last.
@Suite struct ProcessWatchStopsTests {
  /// The names of the stops, in the order of their calls.
  private final class StopRecord: Sendable {
    /// The names, behind a lock.
    private let names = Mutex<[String]>([])

    /// The names now.
    var value: [String] {
      names.withLock { $0 }
    }

    /// Records a stop.
    ///
    /// - Parameter name: The name of the stop.
    func add(_ name: String) {
      names.withLock { $0.append(name) }
    }
  }

  @Test func theStopsRunInTheOrderOfTheExit() async {
    let record = StopRecord()
    let stops = ProcessWatchStops(
      stopCodeContexts: { record.add("codeContexts") },
      stopProfileWatch: { record.add("profiles") },
      stopRuleWatch: { record.add("rules") },
      stopHostWatches: { record.add("hostWatches") })

    await stops.run()

    #expect(record.value == ["codeContexts", "profiles", "rules", "hostWatches"])
  }

  /// The stop of the profile watch of the `models` endpoint ends each stream of the changes of
  /// its profile store.
  @Test func theStopOfTheProfileWatchEndsTheProfileChanges() async throws {
    let fixture = try SettingsGraphFixture(label: "ProcessWatchStopsTests-profiles")
    let profiles = ProfileStore(settingsFolders: fixture.store.settingsFolders)
    let graph = ModelsGraph(
      store: fixture.store, storage: ModelsGraphTests.builtinStorage(), profiles: profiles,
      isChildRun: { false })
    var changes = await profiles.changes().makeAsyncIterator()

    await graph.stopWatchingProfiles()
    let next = await changes.next()

    #expect(next == nil)
  }
}

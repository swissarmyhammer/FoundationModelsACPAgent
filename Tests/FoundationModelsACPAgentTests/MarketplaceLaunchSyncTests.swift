import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsSkills
import Marketplace
import Synchronization
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent
@testable import acp_agent

/// The sync of the marketplaces at the launch of the host (decision of the user,
/// 2026-12-07: "Wait, show progress, let me skip"). The launch waits for the sync and
/// shows a progress line, a person can skip the wait, and an error does not stop the host.
///
/// No test uses the network: a git marketplace is a local repository behind a `file://`
/// URL, and a gate of the transport holds a call until the test releases it.
@Suite struct MarketplaceLaunchSyncTests {
  /// The alias of the git marketplace of each test, thus its id.
  static let marketplaceId = "launch-marketplace"

  /// The profile that the first commit of the marketplace has.
  static let installedProfile = "small"

  /// The profile that a later commit adds.
  static let newProfile = "other"

  /// The secret of the remote URL in ``credentialURL``.
  static let credential = "s3cret"

  /// A remote URL that holds a credential.
  static let credentialURL = "https://user:\(credential)@host/repo.git"

  /// The text of a git error that holds ``credentialURL``.
  static let credentialErrorText = "failed to fetch \(credentialURL): authentication required"

  /// The text of a profile file.
  static let profileText = "standard:\n  - mlx-community/Qwen3-4B-4bit\nrequires: \"0.1.0\"\n"

  /// A launch of one test: the layer, the launch and its steps, and the gate.
  struct Fixture {
    /// The local git marketplace.
    let marketplace: SettingsProfileMarketplacesTests.GitMarketplace

    /// The settings folders over a temporary home.
    let folders: SettingsFolders

    /// The layer of the profiles.
    let marketplaces: SettingsProfileMarketplaces

    /// The transport. It holds each call after ``MarketplaceStoreTableTests/HangingTransport/hang()``.
    let transport = MarketplaceStoreTableTests.HangingTransport()

    /// The stores of the launch. Their marketplace stores use ``transport``.
    let stores: LaunchStores

    /// Makes a git marketplace with one profile, and settings that name it.
    ///
    /// - Throws: The error of the repository or of the settings.
    init() async throws {
      marketplace = try await SettingsProfileMarketplacesTests.makeGitMarketplace()
      folders = try SettingsProfileMarketplacesTests.makeSettingsFolders(
        configYAML: marketplace.configYAML + "\n      alias: \(MarketplaceLaunchSyncTests.marketplaceId)\n")
      marketplaces = SettingsProfileMarketplaces(settingsFolders: folders)
      stores = SettingsProfileMarketplacesTests.makeLaunchStores(over: folders, transport: transport)
    }

    /// Stops the marketplace stores and the watch of the settings. It ends a sync that a skip
    /// left running.
    func stop() async {
      await SettingsProfileMarketplacesTests.stop(stores)
    }

    /// Starts the first model choice of a launch in a task.
    ///
    /// - Parameter launch: The launch.
    /// - Returns: The task. Its value is the chosen name, or `nil` for no default profile.
    func choose(with launch: MarketplaceLaunchSync) -> Task<String?, Never> {
      Task {
        await marketplaces.firstModelChoice(
          cwd: nil, using: ProfileFitStub.allFit, launch: launch, stores: stores.marketplaceStores
        ).name
      }
    }

    /// Waits until a call of the transport holds.
    func waitForTheHeldCall() async {
      _ = await TestWait.first(of: transport.waiting, "a call of the transport holds")
    }

    /// The names of the profiles that the disk has now.
    var profileNames: [String] {
      ProfileLayers(settingsFolders: folders).names(cwd: nil)
    }
  }

  /// The steps of one launch.
  final class Steps: Sendable {
    /// The steps, in order.
    private let steps = Mutex<[MarketplaceLaunchStep]>([])

    /// The steps so far.
    var all: [MarketplaceLaunchStep] {
      steps.withLock { $0 }
    }

    /// Makes a launch that records its steps here.
    ///
    /// - Returns: The launch.
    func makeLaunch() -> MarketplaceLaunchSync {
      MarketplaceLaunchSync { step in self.steps.withLock { $0.append(step) } }
    }
  }

  /// A store whose launch calls a test controls.
  final class ScriptedLaunchStore: LaunchMarketplaceStore {
    /// The error of ``prepareSnapshots()``, or `nil`.
    private let prepareError: (any Error)?

    /// The steps that ``updateAutomatically(reporting:)`` tells, in order.
    private let steps: [ProfileMarketplaceProgress]

    /// Runs in ``updateAutomatically(reporting:)`` before the steps, for example a skip of a
    /// person during the sync.
    private let beforeSteps: @Sendable () -> Void

    /// True after a call of ``updateAutomatically(reporting:)``.
    private let updated = Mutex(false)

    /// Makes a store.
    ///
    /// - Parameters:
    ///   - prepareError: The error of ``prepareSnapshots()``, or `nil`.
    ///   - steps: The steps that ``updateAutomatically(reporting:)`` tells. The default
    ///     tells no step.
    ///   - beforeSteps: Runs before the steps. The default does nothing.
    init(
      prepareError: (any Error)? = nil, steps: [ProfileMarketplaceProgress] = [],
      beforeSteps: @escaping @Sendable () -> Void = {}
    ) {
      self.prepareError = prepareError
      self.steps = steps
      self.beforeSteps = beforeSteps
    }

    /// True after a call of ``updateAutomatically(reporting:)``.
    var didUpdate: Bool {
      updated.withLock { $0 }
    }

    func prepareSnapshots() async throws {
      if let prepareError {
        throw prepareError
      }
    }

    func updateAutomatically(
      reporting progress: @escaping @Sendable (ProfileMarketplaceProgress) -> Void
    ) async throws {
      updated.withLock { $0 = true }
      beforeSteps()
      steps.forEach(progress)
    }
  }

  /// The error of a scripted store.
  struct PrepareError: Error, CustomStringConvertible {
    /// The text of the error.
    let description = "the disk is not readable"
  }

  // MARK: - The wait

  /// The launch waits for the sync, and the first step is the progress line of the
  /// marketplaces that it syncs.
  @Test func theLaunchWaitsForTheSyncAndShowsTheMarketplacesItSyncs() async throws {
    let fixture = try await Fixture()
    let steps = Steps()
    fixture.transport.hang()
    let choice = fixture.choose(with: steps.makeLaunch())
    await fixture.waitForTheHeldCall()

    let whileHeld = steps.all
    fixture.transport.answer()
    _ = await choice.value
    await fixture.stop()

    #expect(whileHeld.first == .syncing(ids: [Self.marketplaceId]))
  }

  /// The launch reads the profiles after the end of the sync: the first launch has the
  /// profile of the first clone.
  @Test func theProfileReadComesAfterTheSync() async throws {
    let fixture = try await Fixture()
    let steps = Steps()
    fixture.transport.hang()
    let choice = fixture.choose(with: steps.makeLaunch())
    await fixture.waitForTheHeldCall()
    fixture.transport.answer()
    _ = await choice.value
    await fixture.stop()

    #expect(fixture.profileNames == [Self.installedProfile])
  }

  // MARK: - The skip

  /// A skip ends the wait at once, also while the remote sends nothing. The launch tells
  /// the skip in its last step, and the host goes on with the installed snapshot.
  @Test func aSkipEndsTheWaitWithTheInstalledSnapshot() async throws {
    let fixture = try await Fixture()
    _ = await fixture.choose(with: Steps().makeLaunch()).value
    try await GitVerbSupport.commitFile(
      named: "\(ProfileFile.folderName)/\(Self.newProfile).yaml", text: Self.profileText,
      message: "add a second profile", in: fixture.marketplace.repository)
    let steps = Steps()
    let launch = steps.makeLaunch()
    fixture.transport.hang()
    let choice = fixture.choose(with: launch)
    await fixture.waitForTheHeldCall()

    launch.skip()
    _ = await choice.value
    let names = fixture.profileNames
    fixture.transport.answer()
    await fixture.stop()

    #expect(steps.all.last == .sync(.skipped(ids: [Self.marketplaceId])))
    #expect(names == [Self.installedProfile])
    #expect(launch.state == .skipped(ids: [Self.marketplaceId]))
  }

  /// A cancel of a sync that the person started with a skip shows no failure: no failed step
  /// reaches the progress, and the state is the skip.
  @Test func aCancelAfterASkipShowsNoFailure() async {
    let steps = Steps()
    let launch = steps.makeLaunch()
    let cancelled = ProfileMarketplaceProgress.finished(
      .failed(id: Self.marketplaceId, error: "cancelled", keptVersion: nil, cause: .cancelled))
    let store = ScriptedLaunchStore(steps: [cancelled], beforeSteps: { launch.skip() })

    await launch.run(over: store, syncing: [Self.marketplaceId])

    #expect(!steps.all.contains(.sync(cancelled)))
    #expect(launch.state == .skipped(ids: [Self.marketplaceId]))
  }

  /// A skip before the sync starts makes no network wait at all.
  @Test func aSkipBeforeTheLaunchMakesNoNetworkWait() async throws {
    let fixture = try await Fixture()
    let steps = Steps()
    let launch = steps.makeLaunch()
    fixture.transport.hang()

    launch.skip()
    _ = await fixture.choose(with: launch).value
    fixture.transport.answer()
    await fixture.stop()

    #expect(
      steps.all == [.syncing(ids: [Self.marketplaceId]), .sync(.skipped(ids: [Self.marketplaceId]))])
  }

  // MARK: - The errors

  /// An error of the preparation does not stop the launch: the sync still runs, and the
  /// state tells the error.
  @Test func aFailedPreparationDoesNotStopTheLaunch() async {
    let store = ScriptedLaunchStore(prepareError: PrepareError())
    let launch = MarketplaceLaunchSync()

    await launch.run(over: store, syncing: [Self.marketplaceId])

    #expect(store.didUpdate)
    #expect(
      launch.state
        == .failed(errors: [MarketplaceLaunchError(text: PrepareError().description)]))
  }

  /// A launch that ends with no error has the state `synced`.
  @Test func aGoodLaunchIsSynced() async {
    let launch = MarketplaceLaunchSync()

    await launch.run(over: ScriptedLaunchStore(), syncing: [Self.marketplaceId])

    #expect(launch.state == .synced)
  }

  // MARK: - The log

  /// The log record of a failed marketplace step holds the id of the marketplace, the kind of
  /// the step and the code of the typed cause (Marketplaces ee3c3ab), and never the error text: a git error text can hold a remote URL with
  /// a credential. The capture records an issue for each record that holds the credential or
  /// the URL.
  @Test func theLogRecordOfAFailedStepHoldsTheIdTheKindAndTheCauseAndNoErrorText() async throws {
    let failed = ProfileMarketplaceProgress.finished(
      .failed(
        id: Self.marketplaceId, error: Self.credentialErrorText, keptVersion: nil,
        cause: .unreachable))
    let store = ScriptedLaunchStore(steps: [failed])
    let idsKey = ACPAgentTelemetry.LogMetadataKey.marketplaceIds

    let records = try await TelemetryCapture.run(
      forbidding: [Self.credential, Self.credentialURL]
    ) { context in
      await MarketplaceLaunchSync().run(over: store, syncing: [Self.marketplaceId])
      return context.logRecords
    }

    let record = try #require(records.first { $0.metadata[idsKey] != nil })
    #expect(record.metadata[idsKey] == .array([.string(Self.marketplaceId)]))
    #expect(record.metadata[ACPAgentTelemetry.LogMetadataKey.eventKind] == "finished.failed")
    #expect(record.metadata[ACPAgentTelemetry.LogMetadataKey.marketplaceSyncCause] == "unreachable")
  }

  // MARK: - The progress line

  /// The progress line of the wait names each marketplace that the launch syncs.
  @Test func theProgressLineNamesTheMarketplacesThatTheLaunchSyncs() {
    #expect(
      AgentComposition.marketplaceProgressLine(.syncing(ids: ["first", "second"]))
        == "Syncing marketplaces: first, second")
  }

  /// The progress line of a skip tells that the launch uses the installed snapshots.
  @Test func theProgressLineOfASkipTellsTheInstalledSnapshots() {
    #expect(
      AgentComposition.marketplaceProgressLine(.sync(.skipped(ids: ["first"])))
        == "Skipped the sync of the marketplaces first: the launch uses the installed snapshots")
  }
}

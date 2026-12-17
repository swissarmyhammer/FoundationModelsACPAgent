import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import GraphQL
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The `models` GraphQL endpoint (TestudoApp ^453zgr3, D183 (c), D100 (d)):
/// the model of each slot, the choices of a slot, their storage, and the
/// changes of the slots and of the disk.
@Suite(.closesHarnesses) struct ModelsGraphTests {
  // MARK: - Fixture

  /// A storage reader with fixed answers, which makes no network request.
  final class FakeStorage: ModelStorageSource, Sendable {
    /// The answer for each reference, by its text form. A reference with no
    /// answer throws ``Missing``.
    private let answers: Mutex<[String: ModelStorageInfo]>

    /// The error of a reference with no answer.
    struct Missing: Error, CustomStringConvertible {
      let ref: String
      var description: String { "no listing for \(ref)" }
    }

    init(_ answers: [String: ModelStorageInfo] = [:]) {
      self.answers = Mutex(answers)
    }

    /// Sets the answer of a reference.
    func set(_ info: ModelStorageInfo) {
      answers.withLock { $0[info.ref.stringValue] = info }
    }

    func storageInfo(of ref: ModelRef) async throws -> ModelStorageInfo {
      guard let info = answers.withLock({ $0[ref.stringValue] }) else {
        throw Missing(ref: ref.stringValue)
      }
      return info
    }
  }

  /// A storage answer.
  static func info(
    _ ref: ModelRef, total: Int64?, present: Int64, state: ModelDiskState, files: [String] = []
  ) -> ModelStorageInfo {
    ModelStorageInfo(
      ref: ref, revision: nil, files: files, totalBytes: total, presentBytes: present,
      diskBytes: present, state: state)
  }

  /// The default profiles of the fixture marketplace, from the largest to
  /// the smallest.
  static let fixtureProfiles = try! ProfileMarketplaceFixture.profiles()

  /// Each different model of the default profiles of the fixture
  /// marketplace.
  static let fixtureModels = ModelsEngine.models(of: fixtureProfiles)

  /// The profile `large` of the fixture marketplace.
  static let large = try! ProfileMarketplaceFixture.profile(named: "large")

  /// The profile `large` as the launch profile of a running agent.
  static var launchedLarge: ProfileConfiguration {
    var profile = ProfileConfiguration(name: "large")
    profile.resolved = large
    return profile
  }

  /// The standard model of the profile `large`, with its drafter.
  static let standard = large.standard[0]
  static let standardDrafter = standard.drafter!

  /// The builtin flash model: the standard model, with its drafter.
  static let flash = large.flash[0]

  /// The model of the profile `small`, with its drafter.
  static let smallModel = try! ProfileMarketplaceFixture.profile(named: "small")
    .standard[0]

  /// The drafter of the model of `small`.
  static let smallDrafter = smallModel.drafter!

  /// A storage with answers for each model and drafter of the default
  /// profiles: the standard model complete, its drafter missing, the model
  /// of `small` complete, its drafter missing, each other model missing.
  static func builtinStorage() -> FakeStorage {
    let storage = FakeStorage()
    for ref in Self.fixtureModels {
      storage.set(info(ref, total: 50, present: 0, state: .missing))
    }
    storage.set(info(standard, total: 1_000, present: 1_000, state: .complete))
    storage.set(info(standardDrafter, total: 200, present: 0, state: .missing))
    storage.set(info(smallModel, total: 300, present: 300, state: .complete))
    storage.set(info(smallDrafter, total: 100, present: 0, state: .missing))
    return storage
  }

  /// The context window of each answer of ``StubFit`` that fits, in
  /// tokens.
  static let stubContextTokens = 40_960

  /// A fit estimate with fixed answers, which counts its calls.
  final class StubFit: ProfileFitEstimating, Sendable {
    /// The answer of each profile, by name. A profile with no answer fits.
    let answers: [String: ProfileFitReport]

    /// The calls, by the name of the profile.
    let calls = Mutex<[String]>([])

    init(_ answers: [String: ProfileFitReport] = [:]) {
      self.answers = answers
    }

    func fitReport(of profile: ProfileDefinition) async -> ProfileFitReport {
      calls.withLock { $0.append(profile.name) }
      return answers[profile.name]
        ?? ProfileFitReport(
          fits: true, requiredBytes: 1, contextTokens: ModelsGraphTests.stubContextTokens,
          budgetBytes: 2)
    }
  }

  /// An endpoint over the store of a settings fixture.
  ///
  /// Its profile store watches no folder (card ^8fyrybd). The file watch of a
  /// profile store gives a PROFILE change for each file event, and an event of
  /// the files that the fixture wrote can come late. Such a change came before
  /// the DISK change that a test reads, and cleared the fit estimates between
  /// two reads. A watch also stayed after the test, because no test stops the
  /// endpoint. A change of `profile` still comes from the settings store.
  static func graph(
    _ fixture: SettingsGraphFixture, storage: FakeStorage = builtinStorage(),
    launched: ProfileConfiguration? = nil, active: [ModelSlot: ModelRef] = [:],
    fit: StubFit? = nil, poll: Duration = .seconds(30)
  ) -> ModelsGraph {
    ModelsGraph(
      store: fixture.store, storage: storage,
      profiles: ProfileStore(settingsFolders: fixture.settingsFolders, watchService: nil),
      launched: launched, active: active, fitEstimator: fit, diskPollInterval: poll)
  }

  /// Runs a document and parses the reply.
  ///
  /// - Parameters:
  ///   - graph: The endpoint.
  ///   - document: The GraphQL document.
  ///   - viewer: The client that makes the call. The default is a person
  ///     (``PersonViewer/device``).
  /// - Returns: The parsed reply.
  static func run(
    _ graph: ModelsGraph, _ document: String, viewer: GraphQLViewer? = PersonViewer.device
  ) async throws -> GraphQLReply {
    try GraphQLReply(
      try await graph.execute(query: document, variables: [:], operationName: nil, viewer: viewer))
  }

  /// The rows of `models`.
  static func rows(_ graph: ModelsGraph) async throws -> [[String: Any]] {
    let reply = try await run(
      graph,
      "{ models { items { slot repo drafter file sizeBytes presentBytes state candidates active "
        + "restartRequired storageError } } }")
    #expect(reply.codes.isEmpty, "\(reply.text)")
    return try #require((reply.data?["models"] as? [String: Any])?["items"] as? [[String: Any]])
  }

  /// The fields of a row of `profiles` that ``profiles(_:selecting:)``
  /// reads when the test names no fields.
  static let profileFields =
    "name description selected active restartRequired downloadBytes presentBytes state "
    + "fit requiredBytes unknownNeedReason budgetBytes fitError models { slot repo drafter sizeBytes state }"

  /// The rows of `profiles`.
  ///
  /// - Parameters:
  ///   - graph: The endpoint.
  ///   - fields: The selection set of a row.
  /// - Returns: The rows.
  static func profiles(_ graph: ModelsGraph, selecting fields: String = profileFields)
    async throws -> [[String: Any]]
  {
    let reply = try await run(graph, "{ profiles { items { \(fields) } } }")
    #expect(reply.codes.isEmpty, "\(reply.text)")
    return try #require((reply.data?["profiles"] as? [String: Any])?["items"] as? [[String: Any]])
  }

  /// The row of one profile of `profiles`.
  static func profile(_ name: String, in rows: [[String: Any]]) throws -> [String: Any] {
    try #require(rows.first { $0["name"] as? String == name })
  }

  /// Selects a profile at the user level.
  static func select(_ name: String, in fixture: SettingsGraphFixture) async throws {
    try await fixture.store.set(
      .string(name), at: ["profile"], level: .user)
  }

  /// The next event of a subscription, as an object.
  static func next(
    _ events: inout AsyncThrowingStream<String, Error>.AsyncIterator
  ) async throws -> [String: Any] {
    let text = try #require(try await events.nextWithDeadline("the next element of events"))
    let reply = try GraphQLReply(text)
    return try #require(reply.data?["changes"] as? [String: Any], "\(text)")
  }

  /// The subscription document.
  static let changesDocument = "subscription { changes { changed reason appliesAt } }"

  // MARK: - models

  /// One row for each slot of the selected profile, in the profile order,
  /// with the first candidate of each slot. The flash row of `large` names
  /// the standard model and its drafter.
  @Test func eachSlotHasOneRow() async throws {
    let fixture = try SettingsGraphFixture(label: "models-rows")

    let rows = try await Self.rows(Self.graph(fixture))

    #expect(rows.map { $0["slot"] as? String } == ["STANDARD", "FLASH", "EMBEDDING", "DECISION"])
    #expect(rows[0]["repo"] as? String == Self.standard.repo)
    #expect(rows[0]["drafter"] as? String == Self.standardDrafter.stringValue)
    #expect(rows[1]["repo"] as? String == Self.flash.repo)
    #expect(rows[1]["drafter"] as? String == Self.standardDrafter.stringValue)
  }

  /// The rows follow `profile`: the slots of `small` name its model and
  /// its drafter.
  @Test func theRowsFollowTheSelectedProfile() async throws {
    let fixture = try SettingsGraphFixture(label: "models-selected-rows")
    try await Self.select("small", in: fixture)

    let rows = try await Self.rows(Self.graph(fixture))

    #expect(rows[0]["repo"] as? String == Self.smallModel.repo)
    #expect(rows[1]["repo"] as? String == Self.smallModel.repo)
    #expect(rows[1]["drafter"] as? String == Self.smallDrafter.stringValue)
  }

  /// The size adds the model and its drafter; the state of a complete
  /// model with a missing drafter is partial.
  @Test func theSizeAndTheStateCoverTheDrafter() async throws {
    let fixture = try SettingsGraphFixture(label: "models-drafter")

    let rows = try await Self.rows(Self.graph(fixture))

    #expect(rows[0]["sizeBytes"] as? Double == 1_200)
    #expect(rows[0]["presentBytes"] as? Double == 1_000)
    #expect(rows[0]["state"] as? String == "PARTIAL")
  }

  /// The state follows the rule of Router: MISSING only when the model and
  /// its drafter are both missing, else PARTIAL when one part is not
  /// complete.
  @Test func missingNeedsTheModelAndTheDrafterMissing() async throws {
    let fixture = try SettingsGraphFixture(label: "models-missing")
    let storage = Self.builtinStorage()
    storage.set(Self.info(Self.standard, total: 1_000, present: 0, state: .missing))
    storage.set(
      Self.info(
        Self.standardDrafter, total: 200, present: 0, state: .partial(presentBytes: 0, totalBytes: 200)))
    let partial = try await Self.rows(Self.graph(fixture, storage: storage))

    storage.set(Self.info(Self.standardDrafter, total: 200, present: 0, state: .missing))
    let missing = try await Self.rows(Self.graph(fixture, storage: storage))

    #expect(partial[0]["state"] as? String == "PARTIAL")
    #expect(missing[0]["state"] as? String == "MISSING")
  }

  /// A model whose read fails has no size, the state MISSING, and the
  /// error text.
  @Test func aFailedReadGivesNoSizeAndTheError() async throws {
    let fixture = try SettingsGraphFixture(label: "models-error")
    let storage = FakeStorage()
    storage.set(Self.info(Self.standard, total: 1_000, present: 1_000, state: .complete))
    storage.set(Self.info(Self.standardDrafter, total: 200, present: 200, state: .complete))

    let rows = try await Self.rows(Self.graph(fixture, storage: storage))

    let embedding = Self.large.embedding[0]
    #expect(rows[2]["repo"] as? String == embedding.repo)
    #expect(rows[2]["sizeBytes"] is NSNull)
    #expect(rows[2]["state"] as? String == "MISSING")
    #expect((rows[2]["storageError"] as? String)?.contains(embedding.stringValue) == true)
  }

  /// With a running agent, `active` names the model of the slot, and a
  /// slot whose model differs from the launch needs a restart.
  @Test func aProfileChangeNeedsARestartOfTheChangedSlots() async throws {
    let fixture = try SettingsGraphFixture(label: "models-restart")
    let graph = Self.graph(
      fixture, launched: Self.launchedLarge, active: [.standard: Self.standard, .flash: Self.flash])
    try await Self.select("small", in: fixture)

    let rows = try await Self.rows(graph)

    #expect(rows[0]["restartRequired"] as? Bool == true)
    #expect(rows[1]["restartRequired"] as? Bool == true)
    #expect(rows[2]["restartRequired"] as? Bool == false)
    #expect(rows[1]["repo"] as? String == Self.smallModel.repo)
    #expect(rows[1]["active"] as? String == Self.flash.stringValue)
  }

  /// With no agent, no slot needs a restart and no model is active.
  @Test func withNoAgentNothingIsActive() async throws {
    let fixture = try SettingsGraphFixture(label: "models-no-agent")

    let rows = try await Self.rows(Self.graph(fixture))

    #expect(rows.allSatisfy { $0["restartRequired"] as? Bool == false })
    #expect(rows.allSatisfy { $0["active"] is NSNull })
  }

  // MARK: - profiles

  /// One row for each default profile, in the order of the list, each with
  /// a model for each slot. With no agent, `large` is selected and no
  /// profile is active; with no estimate, the fit is UNKNOWN.
  @Test func eachBuiltinProfileHasOneRow() async throws {
    let fixture = try SettingsGraphFixture(label: "models-profiles")

    let rows = try await Self.profiles(Self.graph(fixture))

    #expect(rows.map { $0["name"] as? String } == Self.fixtureProfiles.map(\.name))
    #expect(rows.map { $0["description"] as? String } == Self.fixtureProfiles.map(\.description))
    #expect(rows.allSatisfy { ($0["models"] as? [[String: Any]])?.count == 4 })
    #expect(rows.map { $0["selected"] as? Bool } == rows.map { $0["name"] as? String == "large" })
    #expect(rows.allSatisfy { $0["active"] as? Bool == false && $0["restartRequired"] as? Bool == false })
    #expect(rows.allSatisfy { $0["fit"] as? String == "UNKNOWN" && $0["budgetBytes"] is NSNull })
  }

  /// A model of two slots counts one time in `downloadBytes`: `large` names
  /// one model with its drafter in `standard` and `flash`.
  @Test func aModelOfTwoSlotsCountsOneTime() async throws {
    let fixture = try SettingsGraphFixture(label: "models-shared")

    let rows = try await Self.profiles(Self.graph(fixture))

    let large = try Self.profile("large", in: rows)
    // The model 1 000 and the drafter 200 one time, the embedding and the
    // decision models 50 each.
    #expect(large["downloadBytes"] as? Double == 1_300)
    #expect(large["presentBytes"] as? Double == 1_000)
    #expect(large["state"] as? String == "PARTIAL")
    // The model 300 and its drafter 100, the embedding and the decision
    // models 50 each.
    let small = try Self.profile("small", in: rows)
    #expect(small["downloadBytes"] as? Double == 500)
    #expect(small["presentBytes"] as? Double == 300)
  }

  /// The embedding and the decision models of the profiles that a test
  /// writes, each of 50 bytes in ``builtinStorage()`` terms.
  static let writtenEmbedding: ModelRef = "org/written-embedding"
  static let writtenDecision: ModelRef = "org/written-decision"

  /// Writes a profile at the user level whose `standard` and `flash` slots
  /// each name one model with a drafter, and gives a storage with an answer
  /// for each checkpoint of the profile.
  ///
  /// - Parameters:
  ///   - name: The name of the profile.
  ///   - standard: The model of the `standard` slot, with its drafter.
  ///   - flash: The model of the `flash` slot, with its drafter.
  ///   - sizes: The download size of each checkpoint, by its text form.
  ///   - fixture: The fixture.
  /// - Returns: The storage.
  static func writeProfile(
    _ name: String, standard: ModelRef, flash: ModelRef, sizes: [String: Int64],
    in fixture: SettingsGraphFixture
  ) throws -> FakeStorage {
    func entry(_ ref: ModelRef) -> String {
      "  - repo: \(ref.stringValue)\n    drafter: \(ref.drafter?.stringValue ?? "")\n"
    }
    try writeUserFile(
      "description: a profile of a test\nstandard:\n\(entry(standard))flash:\n\(entry(flash))"
        + "embedding:\n  - \(writtenEmbedding.stringValue)\n"
        + "decision:\n  - \(writtenDecision.stringValue)\n",
      at: "\(ProfileFile.folderName)/\(name).yaml", in: fixture)
    let storage = builtinStorage()
    for ref in [writtenEmbedding, writtenDecision] {
      storage.set(info(ref, total: 50, present: 0, state: .missing))
    }
    for (text, size) in sizes {
      storage.set(info(ModelRef(text), total: size, present: 0, state: .missing))
    }
    return storage
  }

  /// A model whose MTP drafter is in its own checkpoint costs that
  /// checkpoint one time: the default profiles `large`, `xlarge` and
  /// `xxlarge` of the product name the repository of the model as the
  /// drafter.
  @Test func aDrafterInTheCheckpointOfItsModelCountsOneTime() async throws {
    let fixture = try SettingsGraphFixture(label: "models-one-checkpoint")
    let model = ModelRef(repo: "org/head-4bit", drafter: "org/head-4bit")
    let storage = try Self.writeProfile(
      "one-checkpoint", standard: model, flash: model, sizes: ["org/head-4bit": 1_000], in: fixture)

    let row = try Self.profile(
      "one-checkpoint", in: try await Self.profiles(Self.graph(fixture, storage: storage)))

    // The checkpoint 1 000 one time, the embedding and the decision models
    // 50 each.
    #expect(row["downloadBytes"] as? Double == 1_100)
  }

  /// A drafter of a repository of its own still costs: two models of two
  /// repositories with one drafter cost the two models, and the drafter one
  /// time.
  @Test func aDrafterOfTwoModelsCountsOneTime() async throws {
    let fixture = try SettingsGraphFixture(label: "models-shared-drafter")
    let storage = try Self.writeProfile(
      "shared-drafter",
      standard: ModelRef(repo: "org/first-4bit", drafter: "org/draft-4bit"),
      flash: ModelRef(repo: "org/second-4bit", drafter: "org/draft-4bit"),
      sizes: ["org/first-4bit": 1_000, "org/second-4bit": 400, "org/draft-4bit": 200], in: fixture)

    let row = try Self.profile(
      "shared-drafter", in: try await Self.profiles(Self.graph(fixture, storage: storage)))

    // The models 1 000 and 400, their one drafter 200, the embedding and
    // the decision models 50 each.
    #expect(row["downloadBytes"] as? Double == 1_700)
  }

  /// A profile whose each model is on disk is COMPLETE, and a size that is
  /// not known gives no download size.
  @Test func theStateAndTheSizeOfAProfile() async throws {
    let fixture = try SettingsGraphFixture(label: "models-profile-state")
    let storage = FakeStorage()
    for ref in Self.fixtureModels + Self.fixtureModels.compactMap(\.drafter) {
      storage.set(Self.info(ref, total: 10, present: 10, state: .complete))
    }
    storage.set(Self.info(Self.smallModel, total: nil, present: 10, state: .complete))

    let rows = try await Self.profiles(Self.graph(fixture, storage: storage))

    #expect(try Self.profile("large", in: rows)["state"] as? String == "COMPLETE")
    #expect(try Self.profile("small", in: rows)["downloadBytes"] is NSNull)
  }

  /// `selected` follows `profile` at the user level. With a running
  /// agent of an other profile, the selected profile needs a restart, and
  /// the profile of the launch is active.
  @Test func selectedFollowsThePreset() async throws {
    let fixture = try SettingsGraphFixture(label: "models-selected")
    let graph = Self.graph(fixture, launched: Self.launchedLarge)
    try await Self.select("small", in: fixture)

    let rows = try await Self.profiles(graph)

    #expect(rows.compactMap { $0["selected"] as? Bool == true ? $0["name"] as? String : nil } == ["small"])
    #expect(try Self.profile("small", in: rows)["restartRequired"] as? Bool == true)
    #expect(try Self.profile("large", in: rows)["active"] as? Bool == true)
    #expect(try Self.profile("large", in: rows)["restartRequired"] as? Bool == false)
  }

  /// The fit of each profile comes from the estimate: FITS with the bytes,
  /// or DOES_NOT_FIT with the reason. The endpoint keeps each estimate
  /// until the settings or the disk change.
  @Test func theFitComesFromTheEstimate() async throws {
    let fixture = try SettingsGraphFixture(label: "models-fit")
    let fit = StubFit([
      "large": ProfileFitReport(
        fits: false, requiredBytes: nil, budgetBytes: 32, failure: "needs 40, has 32"),
      "small": ProfileFitReport(fits: true, requiredBytes: 20, budgetBytes: 32),
    ])
    let graph = Self.graph(fixture, fit: fit)

    let rows = try await Self.profiles(graph)
    _ = try await Self.profiles(graph)

    let large = try Self.profile("large", in: rows)
    #expect(large["fit"] as? String == "DOES_NOT_FIT")
    #expect(large["requiredBytes"] is NSNull)
    #expect(large["budgetBytes"] as? Double == 32)
    #expect(large["fitError"] as? String == "needs 40, has 32")
    let small = try Self.profile("small", in: rows)
    #expect(small["fit"] as? String == "FITS")
    #expect(small["requiredBytes"] as? Double == 20)
    #expect(small["fitError"] is NSNull)
    #expect(fit.calls.withLock { $0 } == Self.fixtureProfiles.map(\.name))
  }

  /// The fields of `contextTokens` and `defaultOrder` of each row, by the
  /// name of the profile.
  ///
  /// - Parameter graph: The endpoint.
  /// - Returns: The rows, by name.
  static func windowRows(_ graph: ModelsGraph) async throws -> [String: [String: Any]] {
    let rows = try await profiles(graph, selecting: "name contextTokens defaultOrder")
    return Dictionary(
      uniqueKeysWithValues: rows.compactMap { row in (row["name"] as? String).map { ($0, row) } })
  }

  /// The window of a profile that fits comes from the estimate.
  @Test func theWindowComesFromTheEstimate() async throws {
    let fixture = try SettingsGraphFixture(label: "models-window")
    let graph = Self.graph(fixture, fit: StubFit())

    let rows = try await Self.windowRows(graph)

    #expect(rows["small"]?["contextTokens"] as? Int == Self.stubContextTokens)
  }

  /// A profile whose need is not known has no window.
  @Test func aProfileWithAnUnknownNeedHasNoWindow() async throws {
    let fixture = try SettingsGraphFixture(label: "models-no-window")
    let fit = StubFit(["large": Self.unsizedModelReport])

    let rows = try await Self.windowRows(Self.graph(fixture, fit: fit))

    #expect(rows["large"]?["contextTokens"] is NSNull)
  }

  /// Each default profile of the marketplace has its place in the
  /// default list of the marketplace, 0 for the first.
  @Test func eachDefaultProfileHasItsPlaceInTheDefaultList() async throws {
    let fixture = try SettingsGraphFixture(
      label: "models-default-order", secretStore: InMemorySecretStore(), profiles: .marketplace)

    let rows = try await Self.windowRows(Self.graph(fixture))

    #expect(rows.mapValues { $0["defaultOrder"] as? Int } == ["large": 0, "medium": 1, "small": 2])
  }

  /// A profile that does not fit has the bytes that it needs, more than the
  /// budget of the machine, when the estimate can compute them.
  @Test func aProfileThatDoesNotFitNeedsMoreThanTheBudget() async throws {
    let fixture = try SettingsGraphFixture(label: "models-required-no-fit")
    let fit = StubFit([
      "large": ProfileFitReport(
        fits: false, requiredBytes: 40, contextTokens: Self.stubContextTokens, budgetBytes: 32,
        failure: "needs 40, has 32")
    ])

    let large = try Self.profile("large", in: try await Self.profiles(Self.graph(fixture, fit: fit)))

    #expect(try #require(large["requiredBytes"] as? Double) > #require(large["budgetBytes"] as? Double))
  }

  /// The report of a profile whose model cannot be sized.
  static let unsizedModelReport = ProfileFitReport(
    fits: false, requiredBytes: nil, budgetBytes: 32, failure: "a model could not be sized",
    unknownNeedReason: .modelNotSized(standard))

  /// A profile whose model cannot be sized has no bytes.
  @Test func aProfileWithAnUnsizedModelHasNoBytes() async throws {
    let fixture = try SettingsGraphFixture(label: "models-unsized-bytes")
    let fit = StubFit(["large": Self.unsizedModelReport])

    let large = try Self.profile("large", in: try await Self.profiles(Self.graph(fixture, fit: fit)))

    #expect(large["requiredBytes"] is NSNull)
  }

  /// A profile whose model cannot be sized gives the reason why its need is
  /// not known.
  @Test func aProfileWithAnUnsizedModelGivesTheReason() async throws {
    let fixture = try SettingsGraphFixture(label: "models-unsized-reason")
    let fit = StubFit(["large": Self.unsizedModelReport])

    let large = try Self.profile("large", in: try await Self.profiles(Self.graph(fixture, fit: fit)))

    #expect(large["unknownNeedReason"] as? String == "MODEL_NOT_SIZED")
  }

  /// A profile whose bytes are known gives no reason.
  @Test func aProfileWithKnownBytesGivesNoReason() async throws {
    let fixture = try SettingsGraphFixture(label: "models-known-reason")

    let rows = try await Self.profiles(Self.graph(fixture, fit: StubFit()))

    #expect(try Self.profile("large", in: rows)["unknownNeedReason"] is NSNull)
  }

  /// With no `profile` at the user level, the selected profile is the
  /// choice of the store, as the load of a session does.
  @Test func noProfileKeySelectsTheChoiceOfTheStore() async throws {
    let fixture = try SettingsGraphFixture(
      label: "models-no-profile-key", secretStore: InMemorySecretStore(),
      defaultProfile: .profile("small"))

    let rows = try await Self.profiles(Self.graph(fixture))

    #expect(
      rows.compactMap { $0["selected"] as? Bool == true ? $0["name"] as? String : nil }
        == ["small"])
  }

  /// A user `profile` that no layer has selects the fallback profile, as
  /// the load of a session does.
  @Test func anUnknownProfileNameSelectsTheFallback() async throws {
    let fixture = try SettingsGraphFixture(label: "models-unknown-on-disk")
    let root = try #require(
      SettingsFoldersFixture.layerRoot(
        of: .user, in: fixture.settingsFolders, workingDirectory: fixture.firstDirectory))
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try "profile: nosuch\n".write(
      to: root.appendingPathComponent(ConfigurationLoader.configFileName),
      atomically: true, encoding: .utf8)

    let rows = try await Self.profiles(Self.graph(fixture))

    #expect(
      rows.map { $0["selected"] as? Bool == true ? $0["name"] as? String : nil }.filter { $0 != nil }
        == [try #require(fixture.store.fallbackProfileName)])
  }

  /// A user `profile` in the old map form with no `preset` gives no name,
  /// and selects the fallback profile, as the load of a session does.
  @Test func theOldMapFormWithNoPresetSelectsTheFallback() async throws {
    let fixture = try SettingsGraphFixture(
      label: "models-old-map-no-preset", secretStore: InMemorySecretStore(),
      defaultProfile: .profile("small"))
    try Self.writeUserFile(
      "profile:\n  standard: [\"mlx-community/Qwen3-4B-4bit\"]\n",
      at: ConfigurationLoader.configFileName, in: fixture)

    let rows = try await Self.profiles(Self.graph(fixture))

    #expect(
      rows.map { $0["selected"] as? Bool == true ? $0["name"] as? String : nil }.filter { $0 != nil }
        == [try #require(fixture.store.fallbackProfileName)])
  }

  /// The text of a profile file that does not decode.
  static let badProfileFileText = "slots: []\n"

  /// Writes a file at the user level of a fixture, as an edit by hand does.
  ///
  /// - Parameters:
  ///   - text: The text of the file.
  ///   - path: The path of the file in the user layer.
  ///   - fixture: The fixture.
  static func writeUserFile(_ text: String, at path: String, in fixture: SettingsGraphFixture)
    throws
  {
    let root = try #require(
      SettingsFoldersFixture.layerRoot(
        of: .user, in: fixture.settingsFolders, workingDirectory: fixture.firstDirectory))
    let file = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: file, atomically: true, encoding: .utf8)
  }

  /// The messages of the errors of a `profiles` read.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The messages.
  static func profileErrors(_ fixture: SettingsGraphFixture) async throws -> [String] {
    try await run(Self.graph(fixture), "{ profiles { items { name selected } } }").messages
  }

  /// A user `profile` value that does not decode is an error of the read,
  /// as it is an error of the load of a session.
  @Test func anUndecodableProfileValueIsAnError() async throws {
    let fixture = try SettingsGraphFixture(label: "models-undecodable-profile")
    try Self.writeUserFile(
      "profile: [small]\n", at: ConfigurationLoader.configFileName, in: fixture)

    #expect(try await !Self.profileErrors(fixture).isEmpty)
  }

  /// A selected profile file that does not decode is an error of the read,
  /// as it is an error of the load of a session.
  @Test func aBadSelectedProfileFileIsAnError() async throws {
    let fixture = try SettingsGraphFixture(label: "models-bad-selected-file")
    try Self.writeUserFile(
      Self.badProfileFileText, at: "\(ProfileFile.folderName)/custom.yaml", in: fixture)
    try Self.writeUserFile("profile: custom\n", at: ConfigurationLoader.configFileName, in: fixture)

    #expect(try await !Self.profileErrors(fixture).isEmpty)
  }

  /// A fallback profile file that does not decode is an error of the read,
  /// not a silent change to the default profile.
  @Test func aBadFallbackProfileFileIsAnError() async throws {
    let fixture = try SettingsGraphFixture(label: "models-bad-fallback-file")
    try Self.writeUserFile(
      Self.badProfileFileText,
      at: "\(ProfileFile.folderName)/\(try #require(fixture.store.fallbackProfileName)).yaml", in: fixture)

    #expect(try await !Self.profileErrors(fixture).isEmpty)
  }

  /// A name that no layer has is refused by the settings store, and the
  /// error names the profiles.
  @Test func anUnknownProfileNameIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "models-unknown")

    let error = await #expect(throws: (any Error).self) {
      try await Self.select("huge", in: fixture)
    }

    #expect(String(describing: try #require(error)).contains("large"))
  }

  // MARK: - changes

  /// A write of `profile` at the user level gives a PROFILE change of each
  /// slot that applies at the next launch.
  @Test func aProfileWriteGivesAProfileChange() async throws {
    let fixture = try SettingsGraphFixture(label: "models-profile-change")
    let graph = Self.graph(fixture)
    var events = try await graph.subscribe(
      query: Self.changesDocument, variables: [:], operationName: nil, viewer: nil
    ).makeAsyncIterator()

    try await Self.select("small", in: fixture)

    let change = try await Self.next(&events)
    #expect(change["changed"] as? [String] == ["standard", "flash", "embedding", "decision"])
    #expect(change["reason"] as? String == "PROFILE")
    #expect(change["appliesAt"] as? String == "NEXT_LAUNCH")
  }

  /// The number of the profile writes of the test of an old cursor: more than one change of
  /// each slot.
  private static let profileWriteCount = 3

  /// A reader from the oldest cursor gets the newest change of each slot, a PROFILE change of
  /// each slot, and no `RESYNC_REQUIRED`: the log keeps the newest change of each key, with no
  /// capacity (card ^dcw3jvw, Extras `KeyedChangeLog`). A live subscriber gates each write: the
  /// log has the change of a write before the next write.
  @Test func anOldCursorGetsTheNewestChangeOfEachSlot() async throws {
    let fixture = try SettingsGraphFixture(label: "models-old-cursor")
    let graph = Self.graph(fixture)
    let cursorReply = try GraphQLReply(
      try await graph.execute(query: "{ cursor }", variables: [:], operationName: nil, viewer: nil))
    let cursor = try #require(cursorReply.data?["cursor"] as? String)
    var live = try await graph.subscribe(
      query: Self.changesDocument, variables: [:], operationName: nil, viewer: nil
    ).makeAsyncIterator()
    for write in 0..<Self.profileWriteCount {
      try await Self.select(write.isMultiple(of: 2) ? "small" : "large", in: fixture)
      _ = try await Self.next(&live)
    }

    var resumed = try await graph.subscribe(
      query: "subscription($after: String) { changes(after: $after) { changed reason } }",
      variables: ["after": .string(cursor)], operationName: nil, viewer: nil
    ).makeAsyncIterator()

    let change = try await Self.next(&resumed)
    #expect(change["changed"] as? [String] == ["standard", "flash", "embedding", "decision"])
    #expect(change["reason"] as? String == "PROFILE")
  }

  /// Only a change that can change `profile` changes the profile.
  @Test func onlyAProfileChangeChangesTheProfile() {
    #expect(!ModelsGraphChangeFeed.changesProfile(["theme"]))
    #expect(ModelsGraphChangeFeed.changesProfile(["profile", "preset"]))
    #expect(ModelsGraphChangeFeed.changesProfile(["profile"]))
    #expect(ModelsGraphChangeFeed.changesProfile(nil))
  }

  /// A model that comes on disk while a subscriber is open gives a DISK
  /// change that applies now, for each slot of the selected profile that
  /// names it: the standard and flash slots of `large` name one model and
  /// one drafter.
  @Test func aModelOnDiskGivesADiskChange() async throws {
    let fixture = try SettingsGraphFixture(label: "models-disk-change")
    let storage = Self.builtinStorage()
    let graph = Self.graph(fixture, storage: storage, poll: .milliseconds(20))
    var events = try await graph.subscribe(
      query: Self.changesDocument, variables: [:], operationName: nil, viewer: nil
    ).makeAsyncIterator()

    storage.set(Self.info(Self.standardDrafter, total: 200, present: 200, state: .complete))

    let change = try await Self.next(&events)
    #expect(change["changed"] as? [String] == ["standard", "flash"])
    #expect(change["reason"] as? String == "DISK")
    #expect(change["appliesAt"] as? String == "NOW")
  }

  /// A model of an other profile that comes on disk gives a DISK change
  /// that names no slot: the state of that profile changed.
  @Test func aModelOfAnOtherProfileGivesADiskChangeWithNoSlot() async throws {
    let fixture = try SettingsGraphFixture(label: "models-disk-other")
    let storage = Self.builtinStorage()
    let graph = Self.graph(fixture, storage: storage, poll: .milliseconds(20))
    var events = try await graph.subscribe(
      query: Self.changesDocument, variables: [:], operationName: nil, viewer: nil
    ).makeAsyncIterator()

    storage.set(Self.info(Self.smallDrafter, total: 100, present: 100, state: .complete))

    let change = try await Self.next(&events)
    #expect(change["changed"] as? [String] == [])
    #expect(change["reason"] as? String == "DISK")
  }

  // MARK: - The agent

  /// The endpoint of a composed agent reads the storage that `compose`
  /// got, thus a test makes no network request.
  @Test func theComposedAgentReadsTheGivenStorage() async throws {
    let storage = FakeStorage()
    for ref in Self.fixtureModels + Self.fixtureModels.compactMap(\.drafter) {
      storage.set(Self.info(ref, total: 7, present: 7, state: .complete))
    }
    let composed = try await composeStubAgent(
      name: "ModelsGraphTests", label: "ModelsGraphTests-storage", modelStorage: storage)

    let rows = try await Self.rows(composed.agent.modelsEndpoint)
    let profiles = try await Self.profiles(composed.agent.modelsEndpoint)

    #expect(rows.allSatisfy { $0["state"] as? String == "COMPLETE" })
    #expect(rows.allSatisfy { $0["storageError"] is NSNull })
    #expect(rows.allSatisfy { $0["active"] is String })
    #expect(try Self.profile("large", in: profiles)["active"] as? Bool == true)
    // The agent gives its router as the fit estimate.
    #expect(profiles.allSatisfy { $0["fit"] as? String != "UNKNOWN" })
    #expect(profiles.allSatisfy { $0["budgetBytes"] is Double })
  }

  /// Each session of the agent mounts the `profiles` group over the one `models` endpoint of the
  /// agent, and no model tool of its own (card ^hz0xypm). The group reads the project layer of
  /// the folder that the call names.
  @Test func aSessionHasTheEndpointOfTheAgentAndNoModelsTool() async throws {
    let composed = try await composeStubAgent(name: "ModelsGraphTests", label: "ModelsGraphTests-agent")
    _ = try await composed.agent.initialize(AgentClientHarness.makeInitializeRequest())
    let folder = makeResolvedDirectory(label: "ModelsGraphTests-agent-cwd")
    let id = try await composed.agent.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: folder)
    ).sessionId

    let surface = await composed.agent.sessions[id]?.surface
    await composed.closeOpenSessions()

    #expect(surface?.tools.contains { $0.name == ModelsGraph.endpointName } == false)
    let endpoint = surface?.graphQLEndpoints.first { $0.name == ModelsGraph.endpointName }
    #expect((endpoint as AnyObject?) === composed.agent.modelsEndpoint)
    let added = try await Self.run(
      composed.agent.modelsEndpoint,
      #"mutation { addProfile(input: {id: "here", layer: PROJECT, cwd: "\#(folder.path)", standard: ["a/b"]}) { layer { name } } }"#
    )
    #expect(try ModelsGraphProfileCatalogTests.layerName(added.object("addProfile")) == "PROJECT")
    let reply = try await Self.run(
      composed.agent.modelsEndpoint,
      #"{ profile(id: "here", cwd: "\#(folder.path)") { layer { name } } }"#)
    #expect(try ModelsGraphProfileCatalogTests.layerName(reply.object("profile")) == "PROJECT")
  }
}

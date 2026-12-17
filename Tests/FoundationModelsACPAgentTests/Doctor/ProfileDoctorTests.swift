import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// `ProfileDoctor` (cli-plan.md §5.12, the Profile row): each model
/// reference is well formed, each one resolves, the cache state says
/// whether the next run downloads, the fit report of the profile says that
/// it fits this machine, the free disk covers the download, and an MTP slot warns.
///
/// Every test drives the component over a scripted ``StubModelResolver``
/// and over an injected fit source and disk figure, so no test asks Hugging
/// Face, no test reads the real model cache, and no finding depends on the
/// machine the suite runs on.
struct ProfileDoctorTests {
  // MARK: - Constants

  /// The number of findings a test that expects exactly one gets.
  private static let oneFinding = 1

  /// The bytes that the scripted profile needs in a fit report: 40 GB.
  private static let requiredBytes: Int64 = 42_949_672_960

  /// How ``requiredBytes`` is stated in a message.
  private static let requiredText = "40.0 GB"

  /// The memory budget of a fit report: 32 GB.
  private static let budgetBytes: Int64 = 34_359_738_368

  /// How ``budgetBytes`` is stated in a message.
  private static let budgetText = "32.0 GB"

  /// The reason of a fit report that does not fit.
  private static let fitFailure = "the largest window that fits is 8,192 tokens; a profile needs 64,000"

  /// The fallback profile of the loader, which the fix of a profile that
  /// does not fit names.
  private static let fallbackName = "small"

  /// The name of the scripted profile.
  private static let profileName = StubProfileConfiguration.definition.name

  /// A fit source where the scripted profile does not fit.
  private static let notFittingSource = ModelsGraphTests.StubFit([
    profileName: ProfileFitReport(
      fits: false, requiredBytes: requiredBytes, budgetBytes: budgetBytes, failure: fitFailure)
  ])

  /// The model of the scripted profile that a fit source cannot size.
  private static let unsizedModel = StubProfileConfiguration.definition.standard[0]

  /// A fit source where the scripted profile does not fit, and the need of
  /// the profile is not known: a model cannot be sized.
  private static let unsizedSource = ModelsGraphTests.StubFit([
    profileName: ProfileFitReport(
      fits: false, requiredBytes: nil, budgetBytes: budgetBytes, failure: fitFailure,
      unknownNeedReason: .modelNotSized(unsizedModel))
  ])

  /// A fit source where the scripted profile fits.
  private static let fittingSource = ModelsGraphTests.StubFit([
    profileName: ProfileFitReport(fits: true, requiredBytes: requiredBytes, budgetBytes: budgetBytes)
  ])

  /// A free-disk figure below the download of the scripted trio.
  private static let smallDiskBytes: Int64 = 1_073_741_824

  /// The bytes one scripted reference must still download.
  private static let downloadBytes: Int64 = 10_737_418_240

  /// How ``smallDiskBytes`` is stated in a message.
  private static let smallDiskText = "1.0 GB"

  /// How the download of the four scripted references of the shipped
  /// profile, each of ``downloadBytes``, is stated in a message: the model
  /// of the standard and flash slots (one download), its MTP drafter, the
  /// embedding model and the decision model.
  private static let wholeDownloadText = "40.0 GB"

  /// The words the message of a reference the cache already holds
  /// carries.
  private static let cachedWords = "already in the model cache"

  /// The words the message of a reference the cache does not hold
  /// carries.
  private static let absentWords = "not in the model cache"

  /// A reference with no owner part, which is malformed.
  private static let malformedReference: ModelRef = "Qwen3-4B-4bit"

  /// A reference that names an MTP build and no drafter, so Router
  /// decodes it plain.
  private static let mtpReference: ModelRef = "mlx-community/Qwen3.8-27B-MTP-4bit"

  /// A drafter that the Hub does not have.
  private static let missingDrafter: ModelRef = "mlx-community/No-Such-MTP-Head"

  /// The key of the standard slot of the default profile.
  private static let standardKey = "large.standard"

  /// The key of the drafter of the standard slot.
  private static let standardDrafterKey = "large.standard.drafter"

  /// The key that each fix names: the user selects a different profile
  /// with `profile: <name>`.
  private static let presetKey = "\"profile: "

  /// The key of the flash slot of the default profile.
  private static let flashKey = "large.flash"

  /// The key of the decision slot of the default profile.
  private static let decisionKey = "large.decision"

  /// The command a fix tells a person to run.
  private static let editCommand = "acp-agent config edit"

  /// The reason a scripted network failure gives.
  private static let unreachableReason = "the host could not be reached"

  /// The timeout a test that proves the timeout injects, in seconds. It
  /// is short, so the test does not wait long for the timeout to fire.
  private static let shortTimeoutSeconds = 0.2

  // MARK: - Helpers

  /// The component over one configuration, one resolver and the two
  /// machine figures.
  ///
  /// - Parameters:
  ///   - configuration: The resolved configuration the checks read.
  ///   - resolver: The scripted resolver.
  ///   - fitSource: The fit source of the memory row.
  ///   - freeDiskBytes: The free disk of the model cache, in bytes.
  ///   - timeoutSeconds: How long one lookup may take.
  ///   - defaultProfile: The default profile of the loader.
  /// - Returns: The component.
  private static func doctor(
    configuration: AgentConfiguration = StubProfileConfiguration.configuration,
    resolver: StubModelResolver = StubModelResolver(),
    fitSource: any ProfileFitEstimating = DoctorMachineFigures.fittingSource,
    freeDiskBytes: Int64 = DoctorMachineFigures.generousDiskBytes,
    timeoutSeconds: Double = ProfileDoctor.resolveTimeoutSeconds,
    defaultProfile: DefaultProfileChoice = .profile(fallbackName)
  ) -> ProfileDoctor {
    ProfileDoctor(
      configuration: configuration, resolver: resolver, fitSource: fitSource,
      freeDiskBytes: freeDiskBytes, timeoutSeconds: timeoutSeconds,
      defaultProfile: defaultProfile)
  }

  /// A configuration whose `standard` slot names one reference.
  ///
  /// - Parameter reference: The reference the slot names.
  /// - Returns: The configuration.
  private static func configuration(standard reference: ModelRef) -> AgentConfiguration {
    var configuration = StubProfileConfiguration.configuration
    configuration.setTestSlot(\.standard, [reference])
    return configuration
  }

  // MARK: - The shipped defaults

  /// The shipped defaults, an all-found resolver and generous figures
  /// give rows and every one of them passes. The fixture decides the
  /// answer, so the result is the same on any machine.
  @Test func theShippedDefaultsWithAGenerousFixtureGiveOnlyPassingRows() async {
    let checks = await Self.doctor().runHealthChecks()

    #expect(!checks.isEmpty)
    #expect(checks.allSatisfy { $0.status == .ok })
  }

  // MARK: - A profile with no file

  /// A profile with no file read is one `.error` whose message is the
  /// error of a profile that no layer has, and never a default model.
  @Test func aProfileWithNoFileGivesTheUnavailableError() async throws {
    let checks = await Self.doctor(configuration: AgentConfiguration()).runHealthChecks()

    let failure = try checks.singleFinding(.error)
    #expect(
      failure.message
        == "no profile is selected, and there is no default profile: no profile file was read")
  }

  // MARK: - The shape check

  /// A reference with no owner part is one `.error` that names the slot
  /// and the reference.
  @Test func aMalformedReferenceGivesOneErrorThatNamesTheSlot() async throws {
    let checks = await Self.doctor(
      configuration: Self.configuration(standard: Self.malformedReference)
    ).runHealthChecks()

    let failure = try checks.singleFinding(.error)
    #expect(failure.name.contains(Self.standardKey))
    #expect(failure.message.contains(Self.malformedReference.stringValue))
    #expect(failure.fix != nil)
  }

  /// A malformed reference is never looked up: the shape check comes
  /// first, so the resolver that refuses every reference it does not
  /// know adds no second failure for it.
  @Test func aMalformedReferenceIsNeverLookedUp() async {
    let resolver = StubModelResolver(
      namedLookups: StubModelResolver.foundLookups(
        of: StubProfileConfiguration.definition.flash + StubProfileConfiguration.definition.embedding
          + StubProfileConfiguration.definition.decision),
      lookup: .notFound)

    let checks = await Self.doctor(
      configuration: Self.configuration(standard: Self.malformedReference),
      resolver: resolver
    ).runHealthChecks()

    #expect(checks.findings(.error).count == Self.oneFinding)
  }

  /// A model that two slots name is checked once, under both slot keys.
  /// The `standard` and `flash` defaults name the same model, and the
  /// next run downloads it one time.
  @Test func aModelThatTwoSlotsNameIsCheckedOnceUnderBothKeys() async throws {
    let shared = StubProfileConfiguration.definition.standard[0]
    let shapeName = "the shape of \(shared.stringValue)"

    let checks = await Self.doctor().runHealthChecks()

    let shapeRows = checks.filter { $0.name.hasSuffix(shapeName) }
    #expect(shapeRows.count == Self.oneFinding)
    let row = try #require(shapeRows.first)
    #expect(row.name.contains(Self.standardKey))
    #expect(row.name.contains(Self.flashKey))
  }

  // MARK: - The resolve check

  /// A reference the resolver does not find is one `.error` that names
  /// the slot and the reference, and whose fix names `config edit`.
  @Test func aReferenceThatIsNotFoundGivesOneErrorWithTheEditFix() async throws {
    let reference = StubProfileConfiguration.definition.standard[0]
    let resolver = StubModelResolver(namedLookups: [reference.stringValue: .notFound])

    let checks = await Self.doctor(resolver: resolver).runHealthChecks()

    let failure = try checks.singleFinding(.error)
    let fix = try #require(failure.fix)
    #expect(failure.name.contains(Self.standardKey))
    #expect(failure.message.contains(reference.stringValue))
    #expect(fix.contains(Self.editCommand))
  }

  /// The decision slot is checked as the other slots are: a decision
  /// reference the resolver does not find is one `.error` that names the
  /// decision slot.
  @Test func aDecisionReferenceThatIsNotFoundGivesOneErrorThatNamesTheSlot() async throws {
    let reference = StubProfileConfiguration.definition.decision[0]
    let resolver = StubModelResolver(namedLookups: [reference.stringValue: .notFound])

    let checks = await Self.doctor(resolver: resolver).runHealthChecks()

    let failure = try checks.singleFinding(.error)
    #expect(failure.name.contains(Self.decisionKey))
  }

  /// A network failure is one `.warning` and no `.error`: an offline
  /// machine with a warm cache still works.
  @Test func aNetworkFailureGivesOneWarningAndNoError() async throws {
    let reference = StubProfileConfiguration.definition.standard[0]
    let resolver = StubModelResolver(
      namedLookups: [
        reference.stringValue: .unreachable(reason: Self.unreachableReason)
      ])

    let checks = await Self.doctor(resolver: resolver).runHealthChecks()

    let warning = try checks.singleFinding(.warning)
    #expect(warning.message.contains(Self.unreachableReason))
    #expect(warning.fix != nil)
    #expect(checks.findings(.error).isEmpty)
  }

  /// A resolver that does not answer in time gives one `.warning`, and
  /// the run ends at the named timeout instead of hanging.
  ///
  /// The proof is by order: the silent lookup answers only after the test
  /// opens its gate, and the test opens the gate after the run returned.
  /// A run that waited for the lookup would never return, and the time
  /// limit would fail the test.
  @Test
  func aResolverThatDoesNotAnswerInTimeWarnsInsideTheNamedTimeout() async throws {
    let reference = StubProfileConfiguration.definition.standard[0]
    let resolver = StubModelResolver(silentReferences: [reference.stringValue])

    let checks = await Self.doctor(
      resolver: resolver, timeoutSeconds: Self.shortTimeoutSeconds
    ).runHealthChecks()
    await resolver.lateAnswers.open()

    let warning = try checks.singleFinding(.warning)
    #expect(warning.message.contains(reference.stringValue))
    #expect(warning.fix != nil)
  }

  /// The component takes ``ProfileDoctor/resolveTimeoutSeconds`` when
  /// the caller states no timeout, so the production run carries the
  /// named bound.
  @Test func theDefaultTimeoutIsTheNamedResolveTimeout() {
    let component = ProfileDoctor(
      configuration: StubProfileConfiguration.configuration, resolver: StubModelResolver(),
      fitSource: DoctorMachineFigures.fittingSource,
      freeDiskBytes: DoctorMachineFigures.generousDiskBytes)

    #expect(component.timeoutSeconds == ProfileDoctor.resolveTimeoutSeconds)
  }

  // MARK: - The cache state

  /// A reference the cache already holds says so, so a person knows the
  /// next run downloads nothing.
  @Test func aCachedReferenceSaysTheNextRunDownloadsNothing() async {
    let checks = await Self.doctor().runHealthChecks()

    #expect(checks.contains { $0.message.contains(Self.cachedWords) })
  }

  /// A reference the cache does not hold says how much the next run
  /// downloads, and it is still a passing row.
  @Test func anAbsentReferenceStatesWhatTheNextRunDownloads() async throws {
    let resolver = StubModelResolver(lookup: .found(downloadBytes: Self.downloadBytes))

    let checks = await Self.doctor(resolver: resolver).runHealthChecks()

    let note = try #require(
      checks.first { $0.message.contains(Self.absentWords) })
    #expect(note.status == .ok)
  }

  // MARK: - The profile files

  /// A profile file that does not decode is one `.warning` that names the
  /// file, and whose fix names the profile delete.
  @Test func aBadProfileFileGivesOneWarning() async throws {
    let error = ProfileFileError.unknownKey(path: "/tmp/profiles/custom.yaml", key: "slots")
    let doctor = ProfileDoctor(
      configuration: StubProfileConfiguration.configuration, resolver: StubModelResolver(),
      fitSource: DoctorMachineFigures.fittingSource,
      freeDiskBytes: DoctorMachineFigures.generousDiskBytes, fileErrors: [error])

    let warning = try await doctor.runHealthChecks().singleFinding(.warning)

    #expect(warning.message == error.description)
    #expect(warning.fix?.contains("acp-agent profiles") == true)
  }

  // MARK: - The memory fit

  /// A profile that does not fit is one `.error` that states the reason of
  /// the fit and the two figures.
  @Test func aProfileThatDoesNotFitGivesOneErrorWithTheReasonAndBothFigures() async throws {
    let checks = await Self.doctor(fitSource: Self.notFittingSource).runHealthChecks()

    let failure = try checks.singleFinding(.error)
    #expect(failure.message.contains(Self.fitFailure))
    #expect(failure.message.contains(Self.requiredText))
    #expect(failure.message.contains(Self.budgetText))
  }

  /// The fix of a profile that does not fit names the fallback profile of
  /// the loader.
  @Test func theFixOfAProfileThatDoesNotFitNamesTheFallbackProfile() async throws {
    let checks = await Self.doctor(fitSource: Self.notFittingSource).runHealthChecks()

    let fix = try #require(try checks.singleFinding(.error).fix)
    #expect(fix.contains(Self.presetKey + Self.fallbackName))
  }

  /// A profile whose need is not known is one `.error` that names the model
  /// that cannot be sized, so a person sees why.
  @Test func anUnknownNeedNamesTheModelThatCannotBeSized() async throws {
    let checks = await Self.doctor(fitSource: Self.unsizedSource).runHealthChecks()

    let failure = try checks.singleFinding(.error)
    #expect(failure.message.contains(Self.unsizedModel.stringValue))
  }

  /// A profile that fits gives an `ok` row that states what the profile
  /// needs of the budget of this machine.
  @Test func aProfileThatFitsStatesWhatItNeedsOfTheBudget() async throws {
    let checks = await Self.doctor(fitSource: Self.fittingSource).runHealthChecks()

    let row = try #require(checks.first { $0.message.contains(Self.requiredText) })
    #expect(row.status == .ok)
    #expect(row.message.contains(Self.budgetText))
  }

  // MARK: - The free disk

  /// A free-disk figure below what must still be downloaded is one
  /// `.error` that states both figures.
  @Test func aFreeDiskFigureBelowTheDownloadGivesOneError() async throws {
    let resolver = StubModelResolver(lookup: .found(downloadBytes: Self.downloadBytes))

    let checks = await Self.doctor(
      resolver: resolver, freeDiskBytes: Self.smallDiskBytes
    ).runHealthChecks()

    let failure = try checks.singleFinding(.error)
    #expect(failure.message.contains(Self.smallDiskText))
    #expect(failure.message.contains(Self.wholeDownloadText))
    #expect(failure.fix != nil)
  }

  /// The words of the row that states what the next run downloads.
  private static let downloadWords = "the next run downloads"

  /// A drafter in the checkpoint of its model adds no download: the profile
  /// that names the repository of the model as the drafter downloads what
  /// the profile with no drafter downloads.
  @Test func aDrafterInTheCheckpointOfItsModelAddsNoDownload() async throws {
    let resolver = StubModelResolver(lookup: .found(downloadBytes: Self.downloadBytes))
    let model = Self.mtpReference
    func download(of standard: ModelRef) async throws -> String {
      let checks = await Self.doctor(
        configuration: Self.configuration(standard: standard), resolver: resolver
      ).runHealthChecks()
      return try #require(checks.last { $0.message.contains(Self.downloadWords) }).message
    }

    let plain = try await download(of: model)
    let withItsHead = try await download(of: ModelRef(repo: model.repo, drafter: model))
    let withAnotherRepository = try await download(
      of: ModelRef(repo: model.repo, drafter: Self.missingDrafter))

    #expect(withItsHead == plain)
    #expect(withAnotherRepository != plain)
  }

  // MARK: - The MTP warning

  /// A slot that names an MTP build with no drafter is exactly one
  /// `.warning`: Router loads a drafter only when the reference names one,
  /// so the build decodes plain. The fix names the `drafter` key.
  @Test func anMTPSlotWithNoDrafterGivesExactlyOneWarning() async throws {
    var configuration = StubProfileConfiguration.configuration
    configuration.setTestSlot(\.flash, [Self.mtpReference])

    let checks = await Self.doctor(configuration: configuration).runHealthChecks()

    let warning = try checks.singleFinding(.warning)
    let fix = try #require(warning.fix)
    #expect(warning.name.contains(Self.flashKey))
    #expect(warning.message.contains(Self.mtpReference.stringValue))
    #expect(fix.contains(Self.presetKey))
  }

  /// An MTP build that names its drafter decodes with MTP, so it gives no
  /// MTP warning, and the drafter itself, an MTP head, gives none either.
  @Test func anMTPSlotWithItsDrafterGivesNoWarning() async {
    let checks = await Self.doctor(
      configuration: Self.configuration(
        standard: ModelRef(repo: Self.mtpReference.repo, drafter: Self.mtpReference))
    ).runHealthChecks()

    checks.expectNoWarning()
  }

  /// The drafter of a reference is looked up as a model of its own: a
  /// drafter the Hub does not have is one `.error` that names the drafter
  /// key of the slot and the drafter.
  @Test func aDrafterThatIsNotFoundGivesOneErrorThatNamesTheDrafterKey() async throws {
    let target = StubProfileConfiguration.definition.standard[0]
    let resolver = StubModelResolver(
      namedLookups: [Self.missingDrafter.stringValue: .notFound])

    let checks = await Self.doctor(
      configuration: Self.configuration(
        standard: ModelRef(repo: target.repo, drafter: Self.missingDrafter)),
      resolver: resolver
    ).runHealthChecks()

    let failure = try checks.singleFinding(.error)
    #expect(failure.name.contains(Self.standardDrafterKey))
    #expect(failure.message.contains(Self.missingDrafter.stringValue))
  }

  /// The shipped defaults name the MTP head of the standard slot as its
  /// drafter, so they give no MTP warning.
  @Test func theShippedDefaultsGiveNoMTPWarning() async {
    let checks = await Self.doctor().runHealthChecks()

    checks.expectNoWarning()
  }

  // MARK: - The fix rule

  /// Every finding this component reports that is not `ok` carries a
  /// fix, over a profile that makes the shape, the resolution, the MTP
  /// head, the memory and the disk all report a fault at once.
  @Test func noWarningOrErrorCarriesANilFix() async {
    var configuration = Self.configuration(standard: Self.malformedReference)
    configuration.setTestSlot(\.flash, [Self.mtpReference])
    let resolver = StubModelResolver(
      namedLookups: [Self.mtpReference.stringValue: .notFound],
      lookup: .found(downloadBytes: Self.downloadBytes))

    let checks = await Self.doctor(
      configuration: configuration, resolver: resolver,
      fitSource: Self.notFittingSource, freeDiskBytes: Self.smallDiskBytes
    ).runHealthChecks()

    #expect(checks.contains { $0.status != .ok })
    #expect(checks.allSatisfy { $0.status == .ok || $0.fix != nil })
  }
}

import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRouter
import Testing

import FoundationModelsACPAgentKanban
@testable import FoundationModelsACPAgent
@testable import acp_agent

/// The doctor component registry of `acp-agent` (cli-plan.md §5.12): the
/// components registered so far, and the fix rule that holds over every
/// finding they report.
///
/// The registry takes an injected resolver and the two machine figures, so
/// the profile component asks no network endpoint here, and no finding
/// depends on the machine the suite runs on.
struct DoctorRegistryTests {
  // MARK: - Constants

  /// A top-level section no schema section is named after, which makes
  /// the configuration component warn.
  private static let unknownSectionName = "surprise"

  /// The group the removed tools component reported in. No component of
  /// the registry may report in it.
  private static let toolsCategory = "tools"

  /// The number of components the registry states.
  private static let registeredComponentCount = 11

  /// The path of stored properties from a `ProfileDoctor` to the metadata
  /// source of its resolver.
  private static let resolverSourcePath = ["resolver", "source"]

  /// The timeout of the test of a Hub that does not answer, in seconds. It
  /// is short, so the test does not wait long for the timeout to fire.
  private static let shortTimeoutSeconds = 0.05

  /// The bytes of the whole stub tree, which a reference with no path
  /// downloads into an empty model cache: the weights file, and the GGUF
  /// file of each default decision candidate of Router.
  private static var stubTreeBytes: Int64 {
    let fileCount = 1 + ProfileDefinition.defaultDecisionCandidates.compactMap(\.path).count
    return Int64(fileCount * StubMetadata.fileBytes)
  }

  // MARK: - Helpers

  /// The registered components over `fixture`'s stack.
  ///
  /// - Parameters:
  ///   - fixture: The two-layer tree the components read.
  ///   - environment: The environment the components read, or `nil` (the
  ///     default) for the environment of `fixture`.
  /// - Returns: The components, in registration order.
  private static func components(
    in fixture: ConfigCommandFixture, environment: [String: String]? = nil
  ) -> [any Doctorable] {
    AcpAgentCommand.Doctor.components(
      workingDirectory: fixture.workspace, environment: environment ?? fixture.environment,
      resolver: StubModelResolver(),
      fitSource: DoctorMachineFigures.fittingSource,
      freeDiskBytes: DoctorMachineFigures.generousDiskBytes,
      scheduleSeams: ScheduleSeams(
        hardwareID: FixedHardwareID(text: ScheduleTestFiles.hardwareID),
        clock: ManualScheduleClock(start: ScheduleTestFiles.start),
        machineName: ScheduleTestFiles.machineName))
  }

  /// The profile component of the registry with the resolver of the model
  /// choice of the current task: the test gives no resolver.
  ///
  /// - Parameter label: The label of the fixture.
  /// - Returns: The profile component.
  /// - Throws: The `#require` failure when the registry has no profile
  ///   component.
  private static func profileDoctorOfTheModelChoice(label: String) throws -> ProfileDoctor {
    let fixture = ConfigCommandFixture(label: label)
    let components = AcpAgentCommand.Doctor.components(
      workingDirectory: fixture.workspace, environment: fixture.environment,
      fitSource: DoctorMachineFigures.fittingSource,
      freeDiskBytes: DoctorMachineFigures.generousDiskBytes)
    return try #require(components.lazy.compactMap { $0 as? ProfileDoctor }.first)
  }

  /// The metadata source of the resolver of one profile component.
  ///
  /// - Parameter doctor: The profile component.
  /// - Returns: The source, or `nil` when the resolver has none.
  private static func resolverSource(of doctor: ProfileDoctor) -> Any? {
    resolverSourcePath.reduce(doctor as Any?) { node, name in
      node.flatMap { Mirror(reflecting: $0).descendant(name) }
    }
  }

  // MARK: - The registry

  /// The registry states the configuration component, the home component, the marketplaces component, the profile component, the
  /// transcripts component, the runtime component, the cluster component, the folder watch
  /// component of the rules, the component of the GraphQL groups, the component of the kanban
  /// files that Empty Trash removed and the component of the machine id, in that order.
  @Test func theRegistryStatesTheComponentsInPlanOrder() {
    let fixture = ConfigCommandFixture(label: "DoctorRegistryTests-registry")

    let components = Self.components(in: fixture)

    #expect(components.count == Self.registeredComponentCount)
    #expect(
      components.map(\.doctorCategory) == [
        ConfigurationDoctor.category, HomeDoctor.category,
        MarketplacesDoctor.category,
        ProfileDoctor.category, TranscriptsDoctor.category, RuntimeDoctor.category, ClusterRouterDoctor.category,
        FolderWatchDoctor.category, ComposedGraphQLDoctor.category, KanbanPurgedFilesDoctor.category,
        MachineIDDoctor.category,
      ])
  }

  /// The components of `doctor` over the profile choice of the agent are
  /// the registered components, not a loader failure.
  @Test func theAgentComponentsAreTheRegisteredComponents() async {
    let fixture = ConfigCommandFixture(label: "DoctorRegistryTests-agent")

    let components = await AcpAgentCommand.Doctor.agentComponents(
      workingDirectory: fixture.workspace, environment: fixture.environment,
      fitSource: ProfileFitStub.allFit)

    #expect(components.count == Self.registeredComponentCount)
  }

  /// The registry states no tools component: the shell has no sandbox to
  /// probe (ACPA-19), so no component reports in the tools group.
  @Test func theRegistryHasNoToolsComponent() {
    let fixture = ConfigCommandFixture(label: "DoctorRegistryTests-no-tools")

    let components = Self.components(in: fixture)

    #expect(!components.contains { $0.doctorCategory == Self.toolsCategory })
  }

  /// `doctor` shows the resolved home: with `ACP_AGENT_HOME`, the home rows
  /// name the synced and the local folder of that home.
  @Test func theHomeRowsNameTheResolvedHome() async throws {
    let fixture = ConfigCommandFixture(label: "DoctorRegistryTests-home")
    let homeFolder = makeResolvedDirectory(label: "DoctorRegistryTests-homeFolder")
    let environment = fixture.environment.merging(
      [AgentComposition.homeVariable: homeFolder.path]) { _, new in new }
    let home = try AgentComposition.home(environment: environment)

    let components = Self.components(in: fixture, environment: environment)
    let homeDoctor = try #require(components.lazy.compactMap { $0 as? HomeDoctor }.first)
    let checks = await homeDoctor.runHealthChecks()

    #expect(checks.contains { $0.message.contains(home.synced.standardizedFileURL.path) })
    #expect(checks.contains { $0.message.contains(home.local.standardizedFileURL.path) })
  }

  /// A profile file of the project layer that does not decode is a
  /// finding of the profile component that names the file.
  @Test func aBadProfileFileIsAFinding() async throws {
    let fixture = ConfigCommandFixture(label: "DoctorRegistryTests-bad-profile")
    let file = try writeProfileFile(
      named: "custom", contents: "slots: []\n", in: fixture.projectDirectory)

    let report = await DoctorRunner(components: Self.components(in: fixture)).run()

    #expect(
      report.checks.contains {
        $0.category == ProfileDoctor.category && $0.status == .warning && $0.message.contains(file.path)
      })
  }

  // MARK: - The resolver of the model choice

  /// With the live choice, the choice of the shipped binary, the profile
  /// component looks up each model at the Hugging Face Hub. The test makes
  /// the component and sends no request.
  @Test func theLiveChoiceLooksUpEachModelAtHuggingFace() throws {
    try AgentComposition.$modelChoice.withValue(.live) {
      let doctor = try Self.profileDoctorOfTheModelChoice(label: "DoctorRegistryTests-live-resolver")

      #expect(Self.resolverSource(of: doctor) is HuggingFaceMetadataSource)
    }
  }

  /// With a stub choice, the profile component reads the stub tree, and
  /// each reference is found with no request to the Hub. Thus a run of
  /// `doctor` in a unit test does not depend on the network.
  ///
  /// The lookup is against the empty model cache of a home of the test, so
  /// the price is the whole stub tree on each machine.
  @Test func aStubChoiceLooksUpEachModelInTheStubTree() async throws {
    try await AgentComposition.$modelChoice.withValue(.stub(chunkGate: nil, script: nil)) {
      let doctor = try Self.profileDoctorOfTheModelChoice(label: "DoctorRegistryTests-stub-resolver")
      let homeFolder = makeResolvedDirectory(label: "DoctorRegistryTests-stub-home")
      let environment = [AgentComposition.homeVariable: homeFolder.path]
      let resolver = AgentComposition.modelResolver(
        home: try AgentComposition.home(environment: environment), environment: environment)

      let lookup = await resolver.lookUp(StubProfileConfiguration.standardModel)

      #expect(Self.resolverSource(of: doctor) is StubMetadata)
      #expect(lookup == .found(downloadBytes: Self.stubTreeBytes))
    }
  }

  // MARK: - A Hub that does not answer

  /// A Hub that does not answer is one warning, and `doctor` exits 5: the
  /// same row and the same exit code as a run of a person whose network is
  /// down. The lookup of the scripted resolver answers only after the run
  /// returned, so the test does not depend on the time of a network answer.
  @Test func aHubThatDoesNotAnswerIsOneWarningAndExitsFive() async throws {
    let reference = StubProfileConfiguration.definition.standard[0]
    let resolver = StubModelResolver(silentReferences: [reference.stringValue])
    let doctor = ProfileDoctor(
      configuration: StubProfileConfiguration.configuration, resolver: resolver,
      fitSource: DoctorMachineFigures.fittingSource,
      freeDiskBytes: DoctorMachineFigures.generousDiskBytes,
      timeoutSeconds: Self.shortTimeoutSeconds)

    let report = await DoctorRunner(components: [doctor]).run()
    await resolver.lateAnswers.open()

    let warning = try report.checks.singleFinding(.warning)
    #expect(warning.message.contains(reference.stringValue))
    #expect(AgentExitCode(doctor: report) == .doctorWarnings)
  }

  // MARK: - The fix rule

  /// Every finding these components report that is not `ok` carries a
  /// fix: a person who reads a warning or a failure is told what to do
  /// about it.
  @Test func noWarningOrErrorCarriesANilFix() async throws {
    let fixture = ConfigCommandFixture(label: "DoctorRegistryTests-fixes")
    try fixture.writeProjectConfig("\(Self.unknownSectionName):\n  key: yes\n")

    let report = await DoctorRunner(components: Self.components(in: fixture)).run()

    #expect(report.checks.contains { $0.status == .warning })
    #expect(report.checks.allSatisfy { $0.status == .ok || $0.fix != nil })
  }
}

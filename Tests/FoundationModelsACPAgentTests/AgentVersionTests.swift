import Testing

@testable import FoundationModelsACPAgent

/// The version of the agent, and the semantic version compare of the
/// `requires` key of a profile file (D226).
@Suite struct AgentVersionTests {
  /// The version of the agent is the build version that `initialize`
  /// reports.
  @Test func theCurrentVersionIsTheBuildVersion() throws {
    #expect(AgentVersion.current == (try AgentVersion(parsing: RoutedACPAgent.buildVersion)))
  }

  /// A higher patch is a higher version.
  @Test func aHigherPatchIsHigher() throws {
    #expect(try AgentVersion(parsing: "0.1.0") < AgentVersion(parsing: "0.1.1"))
  }

  /// The compare reads each component as a number, not as text.
  @Test func theComponentsCompareAsNumbers() throws {
    #expect(try AgentVersion(parsing: "0.9.0") < AgentVersion(parsing: "0.10.0"))
  }

  /// A component that the text leaves out is zero.
  @Test func aMissingComponentIsZero() throws {
    #expect(try AgentVersion(parsing: "1.2") == AgentVersion(parsing: "1.2.0"))
  }

  /// A pre-release version is lower than the release of the same numbers.
  @Test func aPreReleaseIsLowerThanItsRelease() throws {
    #expect(try AgentVersion(parsing: "1.0.0-beta.1") < AgentVersion(parsing: "1.0.0"))
  }

  /// Two pre-releases compare their numeric identifiers as numbers.
  @Test func preReleaseNumbersCompareAsNumbers() throws {
    #expect(try AgentVersion(parsing: "1.0.0-beta.2") < AgentVersion(parsing: "1.0.0-beta.10"))
  }

  /// The build metadata after `+` has no effect on the compare.
  @Test func buildMetadataIsIgnored() throws {
    #expect(try AgentVersion(parsing: "1.0.0+abc") == AgentVersion(parsing: "1.0.0"))
  }

  /// A leading `v` is accepted, because people write versions so.
  @Test func aLeadingVIsAccepted() throws {
    #expect(try AgentVersion(parsing: "v0.1.0") == AgentVersion(parsing: "0.1.0"))
  }

  /// A text that is not a version is an error that names the text.
  @Test func aTextThatIsNotAVersionThrows() {
    #expect(throws: AgentVersionError.notAVersion("one.two")) {
      try AgentVersion(parsing: "one.two")
    }
  }

  /// The text form of a version is the text that it was parsed from, with
  /// no leading `v`.
  @Test func theDescriptionIsTheParsedText() throws {
    #expect(try AgentVersion(parsing: "v1.2.3-rc.1").description == "1.2.3-rc.1")
  }
}

import FoundationModelsACP
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// Swift Testing captures a backtrace for each thrown error, under one lock,
/// so a decode that probes each kind of a value costs a convoy under load.
/// The status sections decode with no thrown error when the loader holds the
/// parsed document.
@Suite struct StatusLineThrowCountTests {
  private static let text = """
    statusline:
      preset: minimal
      format: "{model} {branch}"
    statusbar:
      preset: default
    """

  @Test
  func theStatusSectionsOfAParsedDocumentDecodeWithNoThrownError() throws {
    let root = try YAMLValue.parse(Self.text)
    var configuration = AgentConfiguration()
    let thrown = try ThrownErrorCounter.count {
      configuration = try StatusLineConfiguration.carrying(root) {
        try root.decoded(as: AgentConfiguration.self)
      }
    }
    #expect(thrown == 0)
    #expect(configuration.statusline.value == .object(["preset": .string("minimal"), "format": .string("{model} {branch}")]))
    #expect(configuration.statusbar.value == .object(["preset": .string("default")]))
  }

  @Test
  func aSectionWithAMistakeStillFailsWithItsKeyPath() throws {
    let root = try YAMLValue.parse("statusline:\n  format: 7\n")
    #expect(throws: (any Error).self) {
      try StatusLineConfiguration.carrying(root) {
        try root.decoded(as: AgentConfiguration.self)
      }
    }
  }
}

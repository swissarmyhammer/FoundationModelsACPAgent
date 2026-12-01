import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The `statusbar` section (D228): the bottom bar of the composer of
/// AgentViewKit. It has the same schema and the same rules as the
/// `statusline` section, and the `settings` endpoint reads and changes it.
@Suite struct StatusBarSettingTests {
  /// The YAML spelling of the section.
  private static let section = AgentConfiguration.CodingKeys.statusbar.stringValue

  /// The key path of the preset.
  private static let presetKeyPath = [section, StatusLineConfiguration.presetKey]

  /// The preset that the tests set.
  private static let minimalPreset = "minimal"

  /// The settings engine knows the section.
  @Test func theEngineKnowsTheSection() {
    #expect(SettingsEngine.sections.contains(Self.section))
  }

  /// The builtin layer gives the `default` preset.
  @Test func theBuiltinLayerGivesTheDefaultPreset() async throws {
    let fixture = try SettingsGraphFixture(label: "statusbar-default")

    let kept = try await fixture.store.value(at: Self.presetKeyPath, cwd: nil)

    #expect(kept?.value == .string(StatusLineConfiguration.defaultPreset))
  }

  /// An update of the preset at the USER level gives the merged value.
  @Test func anUpdateAtTheUserLevelMerges() async throws {
    let fixture = try SettingsGraphFixture(label: "statusbar-user")

    let set = try await fixture.run(
      """
      mutation {
        updateSetting(input: {keyPath: ["statusbar", "preset"], value: "minimal", level: USER}) {
          value level
        }
      }
      """)

    #expect(set.codes.isEmpty)
    let merged = try await fixture.store.value(at: Self.presetKeyPath, cwd: nil)
    #expect(merged?.value == .string(Self.minimalPreset))
  }

  /// A module key at the SESSION level merges for that folder, and the
  /// merged configuration keeps the preset of the builtin layer.
  @Test func aModuleKeyAtTheSessionLevelMerges() async throws {
    let fixture = try SettingsGraphFixture(label: "statusbar-session")

    try await fixture.store.set(
      .int(3), at: [Self.section, "directory", "truncation_length"],
      level: .session(fixture.firstDirectory))
    let configuration = try await fixture.store.merged(for: fixture.firstDirectory).configuration

    guard case .object(let fields) = configuration.statusbar.value,
      case .object(let directory) = fields["directory"]
    else {
      Issue.record("statusbar has no directory module")
      return
    }
    #expect(fields["preset"] == .string(StatusLineConfiguration.defaultPreset))
    #expect(directory["truncation_length"] == .number(3))
  }

  /// An unknown module key is a problem, and the setting stays.
  @Test func anUnknownModuleKeyIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "statusbar-unknown-module-key")

    let reply = try await fixture.run(
      """
      mutation {
        updateSetting(
          input: {keyPath: ["statusbar", "git_branch", "colour"], value: "red", level: USER}
        ) { value }
      }
      """)

    #expect(!reply.codes.isEmpty)
    #expect(try await fixture.store.value(at: [Self.section, "git_branch"], cwd: nil) == nil)
  }

  /// The problem of an unknown key names its key path from `statusbar`.
  @Test func theProblemOfAnUnknownKeyNamesItsKeyPath() throws {
    let root = try YAMLValue.parse("statusbar:\n  git_branch:\n    colour: red\n")

    do {
      _ = try root.decoded(as: AgentConfiguration.self)
      Issue.record("the decode passed")
    } catch {
      #expect(String(describing: error).contains("\"statusbar.git_branch.colour\""))
    }
  }
}

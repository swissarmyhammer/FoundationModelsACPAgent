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

  /// Bar preset names that AgentViewKit does not have (D228 c): `minimal`, a preset that is
  /// gone, and a name that never was a preset. The kit gives the default bar for each one.
  private static let unknownBarPresets = ["minimal", "no-such-bar"]

  /// The fields of `value` when it is an object, else `nil`. A test gives
  /// the result to `#require`, so a value that is not an object stops the
  /// test with a failure.
  ///
  /// - Parameter value: The value to read, or `nil`.
  /// - Returns: The fields of the object, or `nil`.
  private static func object(_ value: JSONValue?) -> [String: JSONValue]? {
    guard case .object(let fields) = value else { return nil }
    return fields
  }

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

  /// An unknown bar preset name is not a problem (D228 c): the update at the USER level
  /// passes, and the merged value keeps the name for the kit, which gives the default bar.
  @Test(arguments: unknownBarPresets)
  func anUnknownBarPresetIsAccepted(preset: String) async throws {
    let fixture = try SettingsGraphFixture(label: "statusbar-user")

    let set = try await fixture.run(
      """
      mutation {
        updateSetting(input: {keyPath: ["statusbar", "preset"], value: "\(preset)", level: USER}) {
          value level
        }
      }
      """)

    #expect(set.codes.isEmpty)
    let merged = try await fixture.store.value(at: Self.presetKeyPath, cwd: nil)
    #expect(merged?.value == .string(preset))
  }

  /// A module key at the SESSION level merges for that folder, and the
  /// merged configuration keeps the preset of the builtin layer.
  @Test func aModuleKeyAtTheSessionLevelMerges() async throws {
    let fixture = try SettingsGraphFixture(label: "statusbar-session")

    try await fixture.store.set(
      .int(3), at: [Self.section, "directory", "truncation_length"],
      level: .session(fixture.firstDirectory), byChildRun: false)
    let configuration = try await fixture.store.merged(for: fixture.firstDirectory).configuration

    let fields = try #require(Self.object(configuration.statusbar.value))
    let directory = try #require(Self.object(fields["directory"]))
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

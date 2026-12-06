import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsSkills
import Testing

@testable import FoundationModelsACPAgent

/// A child agent run cannot change the marketplace list through the `settings`
/// engine (D193): not with the key of the list, not with its old name, and not
/// with a parent of them. It can read the list and change each other setting.
@Suite struct ChildRunMarketplaceSettingTests {
  /// The source of the user file.
  private static let first = MarketplaceSource("https://example.com/first.git")

  /// The list that a call writes.
  private static let newList = YAMLValue.array([
    MarketplaceSource("https://example.com/second.git").yamlValue
  ])

  /// The key path of the `tools` section.
  private static let toolsKeyPath = ["tools"]

  /// The key path of the `skills` section, the parent of the old key.
  private static let skillsKeyPath = ["tools", "skills"]

  /// A user file with the list at the new key.
  private static let newKeyText = "tools:\n  marketplaces: [{url: \"\(first.url)\"}]\n"

  /// A user file with the list at the old key.
  private static let oldKeyText = "tools:\n  skills:\n    marketplaces: [{url: \"\(first.url)\"}]\n"

  /// Each call that writes a list, with its value.
  private static let writes: [(keyPath: [String], value: YAMLValue)] = [
    (MarketplacesSettingKey.keyPath, newList),
    (MarketplacesSettingKey.oldKeyPath, newList),
    (toolsKeyPath, .dictionary(["marketplaces": newList])),
    (skillsKeyPath, .dictionary(["marketplaces": newList])),
  ]

  /// Makes a fixture with a user file.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - userText: The text of the user file.
  /// - Returns: The fixture.
  private static func fixture(_ label: String, userText: String) throws -> SettingsGraphFixture {
    let fixture = try SettingsGraphFixture(label: "child-marketplaces-\(label)")
    try ConfigFileFixture.write(userText, in: fixture.userRoot)
    return fixture
  }

  /// The text of the user file.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The text.
  private static func userText(in fixture: SettingsGraphFixture) throws -> String {
    try textOnDisk(at: ConfigCommandFixture.configURL(in: fixture.userRoot))
  }

  /// A child run that writes a list at the user level gets the refusal, and the
  /// file does not change.
  @Test(arguments: writes.indices)
  func aChildRunCannotWriteTheList(write: Int) async throws {
    let fixture = try Self.fixture("set", userText: Self.oldKeyText)
    let (keyPath, value) = Self.writes[write]

    await #expect(throws: SettingsGraphError.childRunMarketplaces) {
      try await ChildRunProfileTests.engine(fixture, isChildRun: true).set(
        value, at: keyPath, level: .user, cwd: nil)
    }
    #expect(try Self.userText(in: fixture) == Self.oldKeyText)
  }

  /// A child run that writes a list at the session level gets the refusal.
  @Test(arguments: writes.indices)
  func aChildRunCannotWriteTheListOfTheProject(write: Int) async throws {
    let fixture = try Self.fixture("set-session", userText: Self.newKeyText)
    let (keyPath, value) = Self.writes[write]
    let cwd = fixture.firstDirectory

    await #expect(throws: SettingsGraphError.childRunMarketplaces) {
      try await ChildRunProfileTests.engine(fixture, isChildRun: true).set(
        value, at: keyPath, level: .session, cwd: cwd.path)
    }
    let setting = try await fixture.store.value(at: MarketplacesSettingKey.keyPath, cwd: cwd)
    #expect(setting?.value == .array([Self.first.yamlValue]))
    #expect(setting?.level == .user)
  }

  /// A child run that removes the list, or a parent of it, gets the refusal,
  /// and the file does not change.
  @Test(arguments: [
    (MarketplacesSettingKey.keyPath, newKeyText), (MarketplacesSettingKey.oldKeyPath, newKeyText),
    (toolsKeyPath, newKeyText), (MarketplacesSettingKey.keyPath, oldKeyText),
    (MarketplacesSettingKey.oldKeyPath, oldKeyText), (toolsKeyPath, oldKeyText),
    (skillsKeyPath, oldKeyText),
  ])
  func aChildRunCannotRemoveTheList(keyPath: [String], userText: String) async throws {
    let fixture = try Self.fixture("clear", userText: userText)

    await #expect(throws: SettingsGraphError.childRunMarketplaces) {
      try await ChildRunProfileTests.engine(fixture, isChildRun: true).clear(
        at: keyPath, level: .user, cwd: nil)
    }
    #expect(try Self.userText(in: fixture) == userText)
  }

  /// A child run reads the list, and writes the `tools` section with the same
  /// list and another tool setting.
  @Test func aChildRunReadsTheListAndChangesAnOtherTool() async throws {
    let fixture = try Self.fixture("other", userText: Self.newKeyText)
    let engine = ChildRunProfileTests.engine(fixture, isChildRun: true)

    let list = try #require(
      try await engine.setting(at: MarketplacesSettingKey.keyPath, cwd: nil)?.value)
    #expect(list == .array([Self.first.yamlValue]))
    try await engine.set(
      .dictionary(["marketplaces": list, "git": .bool(false)]), at: Self.toolsKeyPath, level: .user,
      cwd: nil)

    #expect(try await fixture.store.value(at: ["tools", "git"], cwd: nil)?.value == .bool(false))
    #expect(
      try await fixture.store.value(at: MarketplacesSettingKey.keyPath, cwd: nil)?.value == list)
  }

  /// A root session writes the list with each key path, and removes it.
  @Test func aRootSessionChangesTheList() async throws {
    for (keyPath, value) in Self.writes {
      let fixture = try Self.fixture("root", userText: Self.oldKeyText)
      let engine = ChildRunProfileTests.engine(fixture, isChildRun: false)

      try await engine.set(value, at: keyPath, level: .user, cwd: nil)
      let changed = try await fixture.store.value(at: MarketplacesSettingKey.keyPath, cwd: nil)
      #expect(changed?.value == Self.newList)
      try await engine.clear(at: MarketplacesSettingKey.keyPath, level: .user, cwd: nil)
      let cleared = try await fixture.store.value(at: MarketplacesSettingKey.keyPath, cwd: nil)
      #expect(cleared?.level != .user)
    }
  }

  /// The refusal has the code and the text of the `marketplaces` tool.
  @Test func theRefusalHasTheCodeOfTheMarketplacesTool() {
    let error = SettingsGraphError.childRunMarketplaces

    #expect(error.code == "CHILD_RUN")
    #expect(error.message == SettingsMarketplaceSourceStorage.childRunRefusal)
  }
}

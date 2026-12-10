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

  /// The source of the old key in a file that has the two keys.
  private static let stored = MarketplaceSource("https://example.com/stored.git")

  /// The list of the new key in a file.
  private static let firstList = YAMLValue.array([first.yamlValue])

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

  /// A file with the list at the new key, and a different list at the old key.
  /// The list of the old key does not apply.
  private static let bothKeysText = """
    tools:
      marketplaces: [{url: "\(first.url)"}]
      skills:
        marketplaces: [{url: "\(stored.url)"}]

    """

  /// Each call that writes a list, with its value.
  private static let writes: [(keyPath: [String], value: YAMLValue)] = [
    (MarketplacesSettingKey.keyPath, newList),
    (MarketplacesSettingKey.oldKeyPath, newList),
    (toolsKeyPath, .dictionary(["marketplaces": newList])),
    (skillsKeyPath, .dictionary(["marketplaces": newList])),
  ]

  /// Each call that changes only the list of the old key, in a file with the
  /// list ``firstList`` at the new key: the text of the file, the key path, and
  /// the value, or `nil` for a clear.
  private static let oldListChanges: [(text: String, keyPath: [String], value: YAMLValue?)] = [
    (newKeyText, skillsKeyPath, .dictionary(["marketplaces": newList])),
    (newKeyText, toolsKeyPath, toolsValue(oldList: newList)),
    (bothKeysText, skillsKeyPath, .dictionary(["marketplaces": newList])),
    (bothKeysText, toolsKeyPath, toolsValue(oldList: newList)),
    (bothKeysText, skillsKeyPath, .dictionary([:])),
    (bothKeysText, toolsKeyPath, .dictionary(["marketplaces": firstList])),
    (bothKeysText, MarketplacesSettingKey.keyPath, firstList),
    (bothKeysText, skillsKeyPath, nil),
  ]

  /// A value of the `tools` section with ``firstList`` at the new key.
  ///
  /// - Parameter oldList: The list at the old key.
  /// - Returns: The value.
  private static func toolsValue(oldList: YAMLValue) -> YAMLValue {
    .dictionary(["marketplaces": firstList, "skills": .dictionary(["marketplaces": oldList])])
  }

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
    #expect(setting?.value == Self.firstList)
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

  /// A child run that adds, changes or removes the list of the old key gets the
  /// refusal, also when the list of the new key applies. This is true for the
  /// file of the user and for the file of the project, and the file does not
  /// change.
  @Test(arguments: oldListChanges.indices, [SettingsGraphLevel.user, .session])
  func aChildRunCannotChangeAListThatDoesNotApply(
    change: Int, level: SettingsGraphLevel
  ) async throws {
    let (text, keyPath, value) = Self.oldListChanges[change]
    let fixture = try SettingsGraphFixture(label: "child-marketplaces-stored")
    let cwd = fixture.firstDirectory
    let root = try level == .user ? fixture.userRoot : fixture.sessionRoot(of: cwd)
    try ConfigFileFixture.write(text, in: root)
    let engine = ChildRunProfileTests.engine(fixture, isChildRun: true)

    await #expect(throws: SettingsGraphError.childRunMarketplaces) {
      if let value {
        try await engine.set(value, at: keyPath, level: level, cwd: cwd.path)
      } else {
        try await engine.clear(at: keyPath, level: level, cwd: cwd.path)
      }
    }
    #expect(try textOnDisk(at: ConfigCommandFixture.configURL(in: root)) == text)
  }

  /// A child run that writes a list with the same rendered value and an other
  /// text gets the refusal: a template expression in place of the text, or the
  /// text in place of the expression. The rule of template syntax (^m9778hf)
  /// runs before the rule of the stored list, thus the refusal names the
  /// template; the code is `CHILD_RUN` for both.
  @Test(arguments: [false, true])
  func aChildRunCannotChangeTheTemplateOfAList(storesTemplate: Bool) async throws {
    let template = MarketplaceSource("{{ '\(Self.first.url)' }}")
    let templateText = "tools:\n  marketplaces: [{url: \"\(template.url)\"}]\n"
    let text = storesTemplate ? templateText : Self.newKeyText
    let written = storesTemplate ? Self.first : template
    let fixture = try Self.fixture("template", userText: text)
    let engine = ChildRunProfileTests.engine(fixture, isChildRun: true)
    let applied = try await engine.setting(at: MarketplacesSettingKey.keyPath, cwd: nil)
    #expect(applied?.value == Self.firstList)

    await #expect(throws: SettingsGraphError.childRunTemplate) {
      try await engine.set(
        .dictionary(["marketplaces": .array([written.yamlValue])]), at: Self.toolsKeyPath,
        level: .user, cwd: nil)
    }
    #expect(try Self.userText(in: fixture) == text)
  }

  /// A child run changes the other values below `tools` and `tools.skills`, and
  /// each stored list stays.
  @Test func aChildRunChangesTheOtherValuesBesideEachStoredList() async throws {
    let fixture = try Self.fixture("beside", userText: Self.bothKeysText)
    let engine = ChildRunProfileTests.engine(fixture, isChildRun: true)

    try await engine.set(.bool(false), at: ["tools", "git"], level: .user, cwd: nil)
    try await engine.set(
      .dictionary([
        "marketplaces": Self.firstList, "web": .bool(false),
        "skills": .dictionary(["marketplaces": .array([Self.stored.yamlValue])]),
      ]), at: Self.toolsKeyPath, level: .user, cwd: nil)

    let root = try YAMLValue.parse(Self.userText(in: fixture))
    #expect(root.value(at: ["tools", "web"]) == .bool(false))
    #expect(root.value(at: MarketplacesSettingKey.keyPath) == Self.firstList)
    #expect(
      root.value(at: MarketplacesSettingKey.oldKeyPath) == .array([Self.stored.yamlValue]))
  }

  /// A child run writes and removes `tools.skills` when it holds no list.
  @Test func aChildRunChangesTheSkillsSectionWithNoList() async throws {
    let fixture = try Self.fixture("skills", userText: Self.newKeyText)
    let engine = ChildRunProfileTests.engine(fixture, isChildRun: true)

    try await engine.set(.bool(true), at: Self.skillsKeyPath, level: .user, cwd: nil)
    #expect(
      try await fixture.store.value(at: Self.skillsKeyPath, cwd: nil)?.value == .bool(true))
    try await engine.clear(at: Self.skillsKeyPath, level: .user, cwd: nil)
    #expect(try await fixture.store.value(at: Self.skillsKeyPath, cwd: nil) == nil)
  }

  /// A child run reads the list, and writes the `tools` section with the same
  /// list and another tool setting.
  @Test func aChildRunReadsTheListAndChangesAnOtherTool() async throws {
    let fixture = try Self.fixture("other", userText: Self.newKeyText)
    let engine = ChildRunProfileTests.engine(fixture, isChildRun: true)

    let list = try #require(
      try await engine.setting(at: MarketplacesSettingKey.keyPath, cwd: nil)?.value)
    #expect(list == Self.firstList)
    try await engine.set(
      .dictionary(["marketplaces": list, "web": .bool(false)]), at: Self.toolsKeyPath, level: .user,
      cwd: nil)

    #expect(try await fixture.store.value(at: ["tools", "web"], cwd: nil)?.value == .bool(false))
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

  /// The refusal has the code and the text of the `marketplaces` endpoint.
  @Test func theRefusalHasTheCodeOfTheMarketplacesTool() {
    let error = SettingsGraphError.childRunMarketplaces

    #expect(error.code == "CHILD_RUN")
    #expect(error.message == SettingsMarketplaceSourceStorage.childRunRefusal)
  }
}

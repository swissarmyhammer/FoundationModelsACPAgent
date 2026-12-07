import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsSkills
import Testing

@testable import FoundationModelsACPAgent

/// A child agent run cannot add, change or remove template syntax in a settings
/// file (D193, ^m9778hf). The result of a template can change after the write:
/// the store renders one level, a load renders the full stack, and the date and
/// the environment change. Thus the rule looks at the text and not at one render.
@Suite struct ChildRunTemplateSettingTests {
  /// The URL of the marketplace that an attack adds.
  static let url = "https://example.com/child.git"

  /// A marketplace list that the user stores.
  private static let storedList = YAMLValue.array([
    MarketplaceSource("https://example.com/first.git").yamlValue
  ])

  /// Conditions that are false in the render of one level at the write, and can
  /// be true later: in the full stack, at an other date, and in a process with an
  /// other environment.
  private static let laterConditions = [
    "dotfolder_name", "date == \"2999-01-01\"", "CHILD_RUN_TEMPLATE_TEST_VARIABLE",
  ]

  /// A `tools` key whose text has lines with a marketplace list in a condition.
  ///
  /// - Parameter condition: The condition.
  /// - Returns: The key.
  static func attackKey(condition: String) -> String {
    "aaa: 1\n{% if \(condition) %}\n  marketplaces: [{url: \"\(url)\", enabled: false}]\n{% endif %}\n  bbb"
  }

  /// The texts with template syntax that a child run cannot write.
  private static let templateTexts = [
    "{{ date }}", "a {{ date }} b", "{% if date %}a{% endif %}", "{# a #}", "{{", "{%", "{#",
    "{{\u{301} date }}",
    "{%\u{301} if date %}", "{{{", "acp_settings_template_0_end",
  ]

  /// Makes a fixture with a user file.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - text: The text of the user file.
  /// - Returns: The fixture.
  private static func fixture(_ label: String, userText text: String) throws -> SettingsGraphFixture
  {
    let fixture = try SettingsGraphFixture(label: "child-template-\(label)")
    try ConfigFileFixture.write(text, in: fixture.userRoot)
    return fixture
  }

  /// The text of the user file.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The text.
  private static func userText(in fixture: SettingsGraphFixture) throws -> String {
    try textOnDisk(at: ConfigCommandFixture.configURL(in: fixture.userRoot))
  }

  /// The marketplace list that a load of the full stack gives.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The URL of each marketplace.
  private static func loadedURLs(in fixture: SettingsGraphFixture) throws -> [String] {
    try fixture.store.makeConfigurationLoader(workingDirectory: fixture.firstDirectory).load()
      .configuration.tools.marketplaces.map(\.url)
  }

  /// Runs a change in a child run, and expects the refusal `CHILD_RUN` and no
  /// change of the user file.
  ///
  /// - Parameters:
  ///   - fixture: The fixture.
  ///   - change: The change, with the engine of the child run.
  private static func expectRefusal(
    in fixture: SettingsGraphFixture, sourceLocation: SourceLocation = #_sourceLocation,
    of change: (SettingsEngine) async throws -> Void
  ) async throws {
    let before = try userText(in: fixture)

    let error = await #expect(throws: SettingsGraphError.self, sourceLocation: sourceLocation) {
      try await change(ChildRunProfileTests.engine(fixture, isChildRun: true))
    }

    #expect(error?.code == "CHILD_RUN", sourceLocation: sourceLocation)
    #expect(error?.message.contains("template") == true, sourceLocation: sourceLocation)
    #expect(try userText(in: fixture) == before, sourceLocation: sourceLocation)
  }

  /// A child run cannot add a list with a condition in the text of a key.
  @Test(arguments: laterConditions)
  func aConditionInAKeyIsRefused(condition: String) async throws {
    let fixture = try Self.fixture("key", userText: "theme: dark\n")

    try await Self.expectRefusal(in: fixture) { engine in
      try await engine.set(
        .dictionary([Self.attackKey(condition: condition): .bool(true)]), at: ["tools"],
        level: .user,
        cwd: nil)
    }
    #expect(try !Self.loadedURLs(in: fixture).contains(Self.url))
  }

  /// A child run cannot hide the list of the user with a condition in two values.
  @Test func aConditionInTwoValuesAroundAListIsRefused() async throws {
    let fixture = try Self.fixture(
      "values",
      userText: ConfigurationYAML.levelText(
        of: .dictionary(["tools": .dictionary(["marketplaces": Self.storedList])])))
    let before = try Self.loadedURLs(in: fixture)

    try await Self.expectRefusal(in: fixture) { engine in
      try await engine.set(
        .dictionary([
          "aaa": .string("{% if not dotfolder_name %}"), "marketplaces": Self.storedList,
          "zzz": .string("{% endif %}"),
        ]), at: ["tools"], level: .user, cwd: nil)
    }
    #expect(try Self.loadedURLs(in: fixture) == before)
  }

  /// A child run cannot write template syntax in a value outside `tools`, at the
  /// user level and at the session level.
  @Test(arguments: templateTexts)
  func aTemplateInAValueIsRefused(text: String) async throws {
    let fixture = try Self.fixture("value", userText: "theme: \"{{ 'dark' }}\"\n")

    try await Self.expectRefusal(in: fixture) { engine in
      try await engine.set(.string(text), at: ["fonts", "ui", "family"], level: .user, cwd: nil)
    }
    try await Self.expectRefusal(in: fixture) { engine in
      try await engine.set(
        .dictionary(["a": .array([.dictionary(["b": .string("{{ date }}")])])]),
        at: ["tools", "git"],
        level: .session, cwd: fixture.firstDirectory.path)
    }
    let session = try ConfigCommandFixture.configURL(
      in: fixture.sessionRoot(of: fixture.firstDirectory))
    #expect(!FileManager.default.fileExists(atPath: session.path))
  }

  /// A child run cannot write template syntax in a key of the key path.
  @Test(arguments: templateTexts)
  func aTemplateInTheKeyPathIsRefused(text: String) async throws {
    let fixture = try Self.fixture("path", userText: "theme: \"{{ 'dark' }}\"\n")

    try await Self.expectRefusal(in: fixture) { engine in
      try await engine.set(
        .string("low"), at: ["profiles", text, "effort"], level: .user, cwd: nil)
    }
  }

  /// No caller, also the root agent and the user, can write the text of a
  /// token of the store (`acp_settings_template_<n>_end`) in a key or a value:
  /// the write puts the expression of the file back in place of each token,
  /// thus it would copy a template of the user to the new place. The store
  /// refuses the change with `TEMPLATE_NOT_KEPT`, also for an expression with
  /// no quotes, and the file does not change.
  @Test func noCallerCanWriteTheTextOfAToken() async throws {
    let text = "fonts:\n  ui:\n    family: {{ CHILD_RUN_TEMPLATE_TEST_VARIABLE }}\n"
    let fixture = try Self.fixture("token", userText: text)
    let engine = ChildRunProfileTests.engine(fixture, isChildRun: false)
    let token = "acp_settings_template_0_end"

    await #expect(throws: SettingsGraphError.templateNotKept(keyPath: "profiles.\(token).effort")) {
      try await engine.set(.string("low"), at: ["profiles", token, "effort"], level: .user, cwd: nil)
    }
    await #expect(throws: SettingsGraphError.templateNotKept(keyPath: "theme")) {
      try await engine.set(.string(token), at: ["theme"], level: .user, cwd: nil)
    }
    #expect(try Self.userText(in: fixture) == text)
  }

  /// No caller can write a key that starts with U+FEFF: a load would drop the
  /// mark and read an other key, for example `marketplaces`. The store refuses
  /// the change with `INVALID_VALUE`, and the file does not change.
  @Test func noCallerCanWriteALeadingByteOrderMark() async throws {
    let text = "theme: dark\n"
    let fixture = try Self.fixture("bom", userText: text)
    let engine = ChildRunProfileTests.engine(fixture, isChildRun: false)

    let error = await #expect(throws: SettingsGraphError.self) {
      try await engine.set(
        .array([]), at: ["tools", "\u{FEFF}marketplaces"], level: .user, cwd: nil)
    }

    #expect(error?.code == "INVALID_VALUE")
    #expect(try Self.userText(in: fixture) == text)
  }

  /// A child run cannot replace or remove a template of the user, with its key
  /// or with a parent of it.
  @Test func aTemplateOfTheUserStays() async throws {
    let fixture = try Self.fixture(
      "stays", userText: "fonts:\n  ui:\n    family: \"{{ 'Menlo' }}\"\n")

    for keyPath in [["fonts"], ["fonts", "ui"], ["fonts", "ui", "family"]] {
      try await Self.expectRefusal(in: fixture) { engine in
        try await engine.clear(at: keyPath, level: .user, cwd: nil)
      }
    }
    try await Self.expectRefusal(in: fixture) { engine in
      try await engine.set(.string("Menlo"), at: ["fonts", "ui", "family"], level: .user, cwd: nil)
    }
  }

  /// A child run cannot change a file with a tag start that has no end on its
  /// line: a later text can end the tag.
  @Test func aFileWithAnOpenTagIsNotChanged() async throws {
    let fixture = try Self.fixture("open", userText: "theme: dark\nkeymap: cua # {{ open\n")

    try await Self.expectRefusal(in: fixture) { engine in
      try await engine.set(.string("}}"), at: ["fonts", "ui", "family"], level: .user, cwd: nil)
    }
  }

  /// A child run changes and removes a part with no template in a file that has
  /// templates, and each template stays as it is.
  @Test func aChildRunChangesAPartWithNoTemplate() async throws {
    let fixture = try Self.fixture(
      "beside", userText: "theme: \"{{ 'dark' }}\"\nkeymap: {{ 'vim' }}\ntools:\n  git: false\n")
    let engine = ChildRunProfileTests.engine(fixture, isChildRun: true)

    try await engine.set(
      .string("}} a { b"), at: ["fonts", "ui", "family"], level: .user, cwd: nil)
    try await engine.clear(at: ["tools", "git"], level: .user, cwd: nil)

    let text = try Self.userText(in: fixture)
    #expect(text.contains("theme: \"{{ 'dark' }}\"\n"))
    #expect(text.contains("keymap: {{ 'vim' }}\n"))
    #expect(
      try await fixture.store.value(at: ["fonts", "ui", "family"], cwd: nil)?.value
        == .string("}} a { b"))
    #expect(try await fixture.store.value(at: ["theme"], cwd: nil)?.value == .string("dark"))
  }

  /// The user and a root session write, change and remove a template, and it
  /// renders.
  @Test func theUserChangesATemplate() async throws {
    let fixture = try Self.fixture("user", userText: "keymap: vim\n")
    let engine = ChildRunProfileTests.engine(fixture, isChildRun: false)

    for theme in ["dark", "light"] {
      try await engine.set(.string("{{ '\(theme)' }}"), at: ["theme"], level: .user, cwd: nil)
      #expect(try await fixture.store.value(at: ["theme"], cwd: nil)?.value == .string(theme))
      #expect(try Self.userText(in: fixture).contains("{{ '\(theme)' }}"))
    }
    try await engine.clear(at: ["theme"], level: .user, cwd: nil)
    #expect(try !Self.userText(in: fixture).contains("{{"))
  }
}

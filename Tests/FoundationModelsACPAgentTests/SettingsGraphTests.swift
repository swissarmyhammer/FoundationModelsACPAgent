import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The `settings` GraphQL endpoint (ACPA-17, D100, D75): the merged value of
/// a key and its level, the `updateSetting` and `clearSetting` mutations on
/// each level, and the rules of a secret key.
///
/// Each test uses ``SettingsGraphFixture``: temporary folders and an
/// ``InMemorySecretStore``. The tests of the read after a change use a
/// ``FailingSecretStore``.
@Suite struct SettingsGraphTests {
  // MARK: - Constants

  /// The value of `compaction.trigger` that the user level sets.
  private static let userTrigger = 0.7

  /// The value of `compaction.trigger` that a session level sets.
  private static let sessionTrigger = 0.9

  /// The reference name of the Tavily key: the one Keychain item that the
  /// key can name (card ^42v3rrv).
  private static let referenceName = SecretItemName.webAPIKey(.tavily)

  /// The reference of the Tavily key, as the file holds it.
  private static let reference = "keychain:\(referenceName)"

  /// The reference of the Tavily key that a session level holds. The key
  /// can name only its own item, thus it is the same reference.
  private static let sessionReference = reference

  /// A session `config.yaml` that is not valid YAML, thus the store cannot
  /// read the level.
  private static let brokenYAML = "compaction: [unclosed\n"

  /// The value that the secret store holds for ``referenceName``.
  private static let secretValue = "settings-graph-secret-7c41aa"

  /// A literal key that a call gives for a secret key.
  private static let literalKey = "tvly-literal-0a9d2e"

  /// A user `config.yaml` whose Tavily key is a literal.
  private static let literalYAML = "tools:\n  web:\n    apiKeys:\n      tavily: \(literalKey)\n"

  /// The environment variable that the template test renders. Each process
  /// environment has it.
  private static let templateVariable = "HOME"

  /// A user `config.yaml` that sets `compaction.trigger` inside a block tag.
  private static let blockYAML =
    "{% if \(templateVariable) %}\ncompaction:\n  trigger: \(userTrigger)\n{% endif %}\n"

  /// The name of the golden file of the schema, under `Tests/Fixtures`.
  private static let goldenFileName = "settings.graphql"

  /// A key that no section of the configuration has.
  private static let unknownSection = "nosuchsection"

  /// A working directory that is not an absolute path.
  private static let relativeDirectory = "relative/folder"

  /// One error of each case of ``SettingsGraphError``, for the codes of rule
  /// 8. The values of the cases are of no matter: the code is of the case.
  private static let errorOfEachCase: [SettingsGraphError] = [
    .unknownSection(key: unknownSection),
    .invalidKeyPath(detail: ""),
    .relativeWorkingDirectory(path: relativeDirectory),
    .missingWorkingDirectory,
    .otherSessionWorkingDirectory(path: relativeDirectory),
    .secretNeedsReference(keyPath: ""),
    .templateNotKept(keyPath: ""),
    .invalidValue(detail: ""),
    .noLevel(detail: ""),
    .unreadableSecret(reference: referenceName),
    .nullValue(keyPath: ""),
  ]

  /// Each error code and warning code that the endpoint can give: the code
  /// of each ``SettingsGraphError``, the warning of a read after a change,
  /// and `RESYNC_REQUIRED` of `changes(after:)`.
  private static let endpointCodes =
    errorOfEachCase.map(\.code) + [
      SettingsGraphResolver.readBackWarningCode,
      GraphQLToolkitError.resyncRequired(reason: "").code,
    ]

  // MARK: - The endpoint contract

  /// The endpoint has the name `settings`, the server scope, an SDL schema
  /// that builds, and the response conventions of the toolkit, and it obeys
  /// the endpoint conventions, each code included.
  @Test func theEndpointConforms() async throws {
    let fixture = try SettingsGraphFixture(label: "conformance")

    let problems = await GraphQLEndpointConformance.problems(
      of: fixture.graph, scope: .server, codes: Self.endpointCodes)

    #expect(problems.isEmpty)
    #expect(fixture.graph.name == SettingsGraph.endpointName)
  }

  /// Each type, field, argument and enum value of the schema has a
  /// description, because the agent learns the schema with introspection.
  @Test func eachPartOfTheSchemaHasADescription() throws {
    let fixture = try SettingsGraphFixture(label: "descriptions")

    let undescribed = try GraphQLSchemaDescriptions.undescribed(
      in: buildSchema(source: fixture.graph.schema))

    #expect(undescribed.isEmpty)
  }

  /// The SDL schema is the schema in the golden file.
  @Test func theSchemaMatchesTheGoldenFile() throws {
    let fixture = try SettingsGraphFixture(label: "golden")
    let goldenFile = try PackageRoot.directory()
      .appendingPathComponent("Tests/Fixtures")
      .appendingPathComponent(Self.goldenFileName)

    #expect(GraphQLSchemaGolden.problems(of: fixture.graph.schema, against: goldenFile).isEmpty)
  }

  // MARK: - Query

  /// A query gives the merged value of a key for a session and the level
  /// that set it: the session level, the user level, or the builtin layer.
  @Test func aQueryGivesTheMergedValueAndItsLevel() async throws {
    let fixture = try SettingsGraphFixture(label: "query")
    try await fixture.store.set(
      .double(Self.userTrigger), at: SettingsGraphFixture.triggerKeyPath, level: .user,
      byChildRun: false)
    try await fixture.store.set(
      .double(Self.sessionTrigger), at: SettingsGraphFixture.triggerKeyPath,
      level: .session(fixture.firstDirectory), byChildRun: false)

    let session = try await fixture.setting(
      SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory
    )
    .object("setting")
    let user = try await fixture.setting(
      SettingsGraphFixture.triggerKeyPath, cwd: fixture.secondDirectory
    )
    .object("setting")
    let builtin = try await fixture.setting(["tools", "mcp"], cwd: fixture.firstDirectory)
      .object("setting")

    #expect(session["value"] as? Double == Self.sessionTrigger)
    #expect(session["level"] as? String == SettingsGraphFixture.sessionLevel)
    #expect(session["keyPath"] as? [String] == SettingsGraphFixture.triggerKeyPath)
    #expect(user["value"] as? Double == Self.userTrigger)
    #expect(user["level"] as? String == SettingsGraphFixture.userLevel)
    #expect(builtin["level"] as? String == SettingsGraphFixture.builtinLayer)
  }

  /// An update with no level, with no working directory of the call: the
  /// narrowest level that the call reaches is USER.
  @Test func anUpdateWithNoLevelAndNoSessionChangesTheUserLevel() async throws {
    let fixture = try SettingsGraphFixture(label: "update-no-level-user")

    let reply = try await fixture.run(
      Self.updateWithNoLevel,
      variables: SettingsGraphFixture.variables(keyPath: SettingsGraphFixture.triggerKeyPath, cwd: nil)
        .merging(["value": .number(Number(Self.userTrigger))]) { own, _ in own })

    #expect(try reply.object("updateSetting")["level"] as? String == SettingsGraphFixture.userLevel)
  }

  /// An update with no level, with the working directory of a session: the
  /// narrowest level that the call reaches is SESSION.
  @Test func anUpdateWithNoLevelAndASessionChangesTheSessionLevel() async throws {
    let fixture = try SettingsGraphFixture(label: "update-no-level-session")

    let reply = try await fixture.run(
      Self.updateWithNoLevel,
      variables: SettingsGraphFixture.variables(
        keyPath: SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory
      ).merging(["value": .number(Number(Self.sessionTrigger))]) { own, _ in own })

    #expect(
      try reply.object("updateSetting")["level"] as? String == SettingsGraphFixture.sessionLevel)
  }

  /// An `updateSetting` mutation that names no level.
  private static let updateWithNoLevel = """
    mutation($id: ID!, $value: JSON!, $cwd: String) {
      updateSetting(input: {id: $id, value: $value, cwd: $cwd}) { level }
    }
    """

  /// A key that no layer and no builtin default has gives `null`.
  @Test func aKeyWithNoValueGivesNull() async throws {
    let fixture = try SettingsGraphFixture(label: "null")

    let reply = try await fixture.setting(
      ["compaction", "hardCeiling"], cwd: fixture.firstDirectory)

    #expect(reply.codes.isEmpty)
    #expect(reply.data?["setting"] is NSNull)
  }

  /// The names of the sections in a reply of the `sections` query.
  ///
  /// - Parameter reply: The reply of a query with `items { name }`.
  /// - Returns: The names, in order.
  private static func sectionNames(in reply: GraphQLReply) -> [String] {
    let page = reply.data?["sections"] as? [String: Any]
    return (page?["items"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
  }

  /// The `sections` query gives the top-level keys of the configuration.
  @Test func theSectionsAreTheKeysOfTheConfiguration() async throws {
    let fixture = try SettingsGraphFixture(label: "sections")

    let reply = try await fixture.run("{ sections(first: 100) { items { name } } }")

    #expect(
      Self.sectionNames(in: reply) == AgentConfiguration.CodingKeys.allCases.map(\.stringValue))
  }

  /// The `tools` setting offers no `git` key and no `kanban` key: the two groups are always on
  /// and have no switch (card ^zrrkt8x).
  @Test func theToolsSettingHasNoGitOrKanbanKey() async throws {
    let fixture = try SettingsGraphFixture(label: "tools-keys")

    let reply = try await fixture.run(#"{ setting(id: "tools") { value } }"#)

    let value = (reply.data?["setting"] as? [String: Any])?["value"] as? [String: Any]
    let keys = Set(try #require(value).keys)
    #expect(keys.isDisjoint(with: ["git", "kanban"]), "\(keys)")
  }

  // MARK: - The theme

  /// The key path of the theme: one top-level string.
  private static let themeKeyPath = [AgentConfiguration.CodingKeys.theme.stringValue]

  /// The document that reads the theme at the user level.
  private static let themeQuery = "{ setting(id: \"theme\") { value level } }"

  /// The `sections` query names the theme.
  @Test func theSectionsNameTheTheme() async throws {
    let fixture = try SettingsGraphFixture(label: "theme-section")

    let reply = try await fixture.run("{ sections(first: 100) { items { name } } }")

    #expect(Self.sectionNames(in: reply).contains("theme"))
  }

  /// With no file, a read gives `system` from the builtin layer.
  @Test func theThemeReadsAsSystemFromTheBuiltinLayer() async throws {
    let fixture = try SettingsGraphFixture(label: "theme-default")

    let reply = try await fixture.run(Self.themeQuery)

    #expect(reply.codes.isEmpty)
    let result = try reply.object("setting")
    #expect(result["value"] as? String == AgentTheme.system.rawValue)
    #expect(result["level"] as? String == "BUILTIN")
  }

  /// A `set` of the theme on the user level needs no working directory, as
  /// for a Settings scene, and a clear gives the default again.
  @Test func aThemeSetsAndClearsOnTheUserLevelWithNoWorkingDirectory() async throws {
    let fixture = try SettingsGraphFixture(label: "theme-user")

    let set = try await fixture.run(
      """
      mutation {
        updateSetting(input: {id: "theme", value: "dark", level: USER}) { value level }
      }
      """)

    #expect(set.codes.isEmpty)
    let changed = try set.object(SettingsGraphFixture.updateField)
    #expect(changed["value"] as? String == AgentTheme.dark.rawValue)
    #expect(changed["level"] as? String == SettingsGraphFixture.userLevel)

    let clear = try await fixture.run(
      "mutation { clearSetting(input: {id: \"theme\", level: USER}) { value level } }")

    #expect(clear.codes.isEmpty)
    let cleared = try await fixture.store.value(at: Self.themeKeyPath, cwd: nil)
    #expect(cleared?.value == .string(AgentTheme.system.rawValue))
  }

  /// A value that is not a choice is refused, and the setting stays.
  @Test func aThemeThatIsNotAChoiceIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "theme-refused")

    let reply = try await fixture.run(
      """
      mutation {
        updateSetting(input: {id: "theme", value: "blue", level: USER}) { value level }
      }
      """)

    #expect(!reply.codes.isEmpty)
    let kept = try await fixture.store.value(at: Self.themeKeyPath, cwd: nil)
    #expect(kept?.value == .string(AgentTheme.system.rawValue))
  }

  // MARK: - The keymap and the fonts

  /// The key path of the keymap: one top-level string.
  private static let keymapKeyPath = [AgentConfiguration.CodingKeys.keymap.stringValue]

  /// The key path of the size of the code font.
  private static let codeFontSizeKeyPath = [
    AgentConfiguration.CodingKeys.fonts.stringValue,
    FontsConfiguration.CodingKeys.code.stringValue,
    FontRoleConfiguration.CodingKeys.size.stringValue,
  ]

  /// The keymap reads as `cua` from the builtin layer.
  @Test func theKeymapReadsAsCuaFromTheBuiltinLayer() async throws {
    let fixture = try SettingsGraphFixture(label: "keymap-default")

    let reply = try await fixture.run("{ setting(id: \"keymap\") { value level } }")

    #expect(reply.codes.isEmpty)
    let kept = try await fixture.store.value(at: Self.keymapKeyPath, cwd: nil)
    #expect(kept?.value == .string(AgentKeymap.cua.rawValue))
  }

  /// A `set` of the keymap on the user level needs no working directory,
  /// and a clear gives the default again (the Keymap commands of a host).
  @Test func aKeymapSetsAndClearsOnTheUserLevelWithNoWorkingDirectory() async throws {
    let fixture = try SettingsGraphFixture(label: "keymap-user")

    let set = try await fixture.run(
      """
      mutation {
        updateSetting(input: {id: "keymap", value: "vim", level: USER}) { value level }
      }
      """)

    #expect(set.codes.isEmpty)
    let changed = try set.object(SettingsGraphFixture.updateField)
    #expect(changed["value"] as? String == AgentKeymap.vim.rawValue)
    #expect(changed["level"] as? String == SettingsGraphFixture.userLevel)

    let clear = try await fixture.run(
      "mutation { clearSetting(input: {id: \"keymap\", level: USER}) { value level } }")

    #expect(clear.codes.isEmpty)
    let cleared = try await fixture.store.value(at: Self.keymapKeyPath, cwd: nil)
    #expect(cleared?.value == .string(AgentKeymap.cua.rawValue))
  }

  /// A keymap that is not a choice is refused, and the setting stays.
  @Test func aKeymapThatIsNotAChoiceIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "keymap-refused")

    let reply = try await fixture.run(
      """
      mutation {
        updateSetting(input: {id: "keymap", value: "nano", level: USER}) { value level }
      }
      """)

    #expect(!reply.codes.isEmpty)
    let kept = try await fixture.store.value(at: Self.keymapKeyPath, cwd: nil)
    #expect(kept?.value == .string(AgentKeymap.cua.rawValue))
  }

  /// The size of a font role sets on the user level.
  @Test func aFontSizeSetsOnTheUserLevel() async throws {
    let fixture = try SettingsGraphFixture(label: "fonts-user")

    let set = try await fixture.run(
      """
      mutation {
        updateSetting(input: {id: "fonts.code.size", value: 14, level: USER}) {
          value level
        }
      }
      """)

    #expect(set.codes.isEmpty)
    let changed = try await fixture.store.value(at: Self.codeFontSizeKeyPath, cwd: nil)
    #expect(changed?.value == .int(14) || changed?.value == .double(14))
  }

  // MARK: - Numbers and null

  /// The key path of `compaction.toolOutputLimit`, a key of type `Int`.
  private static let toolOutputLimitKeyPath = [
    AgentConfiguration.CodingKeys.compaction.stringValue,
    CompactionConfiguration.CodingKeys.toolOutputLimit.stringValue,
  ]

  /// A whole number for an `Int` key.
  private static let wholeLimit = 3

  /// A number with a fraction, which an `Int` key refuses.
  private static let fractionLimit = 3.5

  /// A fraction for the `Double` key `compaction.trigger`.
  private static let fractionTrigger = 0.5

  /// The variables of an update mutation of the user level, decoded from
  /// JSON text as the GraphQL tunnel decodes them. Thus each number has
  /// the storage type that `JSONDecoder` gives to `Map`.
  ///
  /// - Parameters:
  ///   - keyPath: The key path.
  ///   - valueJSON: The value as JSON text.
  /// - Returns: The variables.
  /// - Throws: An error of `JSONDecoder` for text that is not valid JSON.
  private static func decodedVariables(keyPath: [String], valueJSON: String) throws
    -> [String: Map]
  {
    var variables = try JSONDecoder().decode(
      [String: Map].self, from: Data("{\"value\": \(valueJSON)}".utf8))
    variables["id"] = .string(keyPath.joined(separator: "."))
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    return variables
  }

  /// A whole number from JSON variables sets an `Int` key, and the key
  /// reads back as an `Int`.
  @Test func aWholeNumberSetsAnIntKey() async throws {
    let fixture = try SettingsGraphFixture(label: "int-whole")

    _ = try await fixture.run(
      SettingsGraphFixture.setMutation,
      variables: Self.decodedVariables(
        keyPath: Self.toolOutputLimitKeyPath, valueJSON: "\(Self.wholeLimit)"))

    let stored = try await fixture.store.value(at: Self.toolOutputLimitKeyPath, cwd: nil)
    #expect(stored?.value == .int(Self.wholeLimit))
  }

  /// A whole number as a literal of the document sets an `Int` key.
  @Test func aWholeNumberLiteralSetsAnIntKey() async throws {
    let fixture = try SettingsGraphFixture(label: "int-literal")

    _ = try await fixture.run(
      """
      mutation {
        updateSetting(
          input: {id: "compaction.toolOutputLimit", value: \(Self.wholeLimit), level: USER}
        ) { value }
      }
      """)

    let stored = try await fixture.store.value(at: Self.toolOutputLimitKeyPath, cwd: nil)
    #expect(stored?.value == .int(Self.wholeLimit))
  }

  /// A number with a fraction for an `Int` key is refused with
  /// `INVALID_VALUE`.
  @Test func aFractionForAnIntKeyIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "int-fraction")

    let reply = try await fixture.run(
      SettingsGraphFixture.setMutation,
      variables: Self.decodedVariables(
        keyPath: Self.toolOutputLimitKeyPath, valueJSON: "\(Self.fractionLimit)"))

    #expect(reply.codes == [SettingsGraphError.invalidValue(detail: "").code])
  }

  /// A fraction still sets a `Double` key.
  @Test func aFractionSetsADoubleKey() async throws {
    let fixture = try SettingsGraphFixture(label: "double-fraction")

    _ = try await fixture.run(
      SettingsGraphFixture.setMutation,
      variables: Self.decodedVariables(
        keyPath: SettingsGraphFixture.triggerKeyPath, valueJSON: "\(Self.fractionTrigger)"))

    let stored = try await fixture.store.value(at: SettingsGraphFixture.triggerKeyPath, cwd: nil)
    #expect(stored?.value == .double(Self.fractionTrigger))
  }

  /// A `null` value is refused with `INVALID_VALUE`: a mutation removes a
  /// key with `clearSetting`.
  @Test func aNullValueIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "null-value")

    let reply = try await fixture.run(
      """
      mutation {
        updateSetting(input: {id: "compaction.toolOutputLimit", value: null, level: USER}) {
          value
        }
      }
      """)

    #expect(reply.codes == [SettingsGraphError.nullValue(keyPath: "").code])
  }

  /// The message of a refused `null` value names `clearSetting`.
  @Test func theMessageOfANullValueNamesClearSetting() async throws {
    let fixture = try SettingsGraphFixture(label: "null-message")

    let reply = try await fixture.run(
      """
      mutation {
        updateSetting(input: {id: "compaction.toolOutputLimit", value: null, level: USER}) {
          value
        }
      }
      """)

    #expect(reply.messages.contains { $0.contains(SettingsGraphFixture.clearField) })
  }

  // MARK: - Mutations

  /// A `set` on the user level changes the value of each session
  /// that does not set the key.
  @Test func aSetOnTheUserLevelWorks() async throws {
    let fixture = try SettingsGraphFixture(label: "set-user")

    let reply = try await fixture.set(
      .number(Number(Self.userTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)

    #expect(reply.codes.isEmpty)
    let result = try reply.object(SettingsGraphFixture.updateField)
    #expect(result["value"] as? Double == Self.userTrigger)
    #expect(result["level"] as? String == SettingsGraphFixture.userLevel)
    let other = try await fixture.store.value(
      at: SettingsGraphFixture.triggerKeyPath, cwd: fixture.secondDirectory)
    #expect(other == SettingsValue(value: .double(Self.userTrigger), level: .user))
  }

  /// A `set` on the session level wins for that session only.
  @Test func aSetOnTheSessionLevelWorks() async throws {
    let fixture = try SettingsGraphFixture(label: "set-session")
    try await fixture.store.set(
      .double(Self.userTrigger), at: SettingsGraphFixture.triggerKeyPath, level: .user,
      byChildRun: false)

    let reply = try await fixture.set(
      .number(Number(Self.sessionTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.sessionLevel, cwd: fixture.firstDirectory)

    let result = try reply.object(SettingsGraphFixture.updateField)
    #expect(result["value"] as? Double == Self.sessionTrigger)
    #expect(result["level"] as? String == SettingsGraphFixture.sessionLevel)
    let other = try await fixture.store.value(
      at: SettingsGraphFixture.triggerKeyPath, cwd: fixture.secondDirectory)
    #expect(other == SettingsValue(value: .double(Self.userTrigger), level: .user))
  }

  /// A `clear` on the session level makes the user value apply again.
  @Test func aClearOnTheSessionLevelRestoresTheUserValue() async throws {
    let fixture = try SettingsGraphFixture(label: "clear-session")
    try await fixture.store.set(
      .double(Self.userTrigger), at: SettingsGraphFixture.triggerKeyPath, level: .user,
      byChildRun: false)
    try await fixture.store.set(
      .double(Self.sessionTrigger), at: SettingsGraphFixture.triggerKeyPath,
      level: .session(fixture.firstDirectory), byChildRun: false)

    let reply = try await fixture.clear(
      SettingsGraphFixture.triggerKeyPath, level: SettingsGraphFixture.sessionLevel,
      cwd: fixture.firstDirectory)

    let result = try reply.object(SettingsGraphFixture.clearField)
    #expect(result["value"] as? Double == Self.userTrigger)
    #expect(result["level"] as? String == SettingsGraphFixture.userLevel)
  }

  /// A document is strict: each old name of a mutation, an argument, an
  /// `input` field or the subscription fails validation, and the correction
  /// names the name of the schema.
  @Test(arguments: SettingsOldName.all)
  func anOldNameGetsTheCorrection(oldName: SettingsOldName) async throws {
    let fixture = try SettingsGraphFixture(label: "old-names")
    var variables = SettingsGraphFixture.variables(
      keyPath: SettingsGraphFixture.triggerKeyPath, cwd: fixture.firstDirectory)
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    variables["value"] = .number(Number(Self.userTrigger))

    let reply = try await oldName.run(in: fixture, variables: variables)

    #expect(Set(reply.codes) == [GraphQLReply.validationFailedCode], "\(reply.text)")
    #expect(
      reply.corrections.contains { $0.contains("\"\(oldName.to)\"") }, "\(reply.text)")
    let stored = try await fixture.store.value(at: SettingsGraphFixture.triggerKeyPath, cwd: nil)
    #expect(stored == nil)
  }

  /// A change that would lose a template construct of the file is refused
  /// with a clear error, and the file does not change.
  @Test func aChangeThatWouldLoseATemplateIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "template")
    let userRoot = try fixture.userRoot
    try ConfigFileFixture.write(Self.blockYAML, in: userRoot)

    let reply = try await fixture.set(
      .number(Number(Self.sessionTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)

    #expect(reply.codes == [SettingsGraphError.templateNotKept(keyPath: "").code])
    #expect(
      reply.messages.first?.contains(SettingsGraphFixture.triggerKeyPath.joined(separator: "."))
        == true)
    #expect(try textOnDisk(at: ConfigCommandFixture.configURL(in: userRoot)) == Self.blockYAML)
  }

  /// A key path whose first key is not a section of the configuration is
  /// refused, and the error names the sections.
  @Test func aKeyOutsideTheSectionsIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "unknown-section")

    let reply = try await fixture.set(
      .bool(true), at: [Self.unknownSection, "key"], level: SettingsGraphFixture.userLevel,
      cwd: fixture.firstDirectory)

    #expect(reply.codes == [SettingsGraphError.unknownSection(key: "").code])
    #expect(
      reply.messages.first?.contains(AgentConfiguration.CodingKeys.compaction.stringValue) == true)
  }

  /// A working directory that is not an absolute path is refused.
  @Test func aRelativeWorkingDirectoryIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "relative")

    let reply = try await fixture.run(
      SettingsGraphFixture.settingQuery,
      variables: [
        "id": .string(SettingsGraphFixture.triggerKeyPath.joined(separator: ".")),
        "cwd": .string(Self.relativeDirectory),
      ])

    #expect(reply.codes == [SettingsGraphError.relativeWorkingDirectory(path: "").code])
  }

  // MARK: - No working directory

  /// The endpoint has no session folder, thus it refuses a `set` and a
  /// `clear` on the session level that give no working directory, and the
  /// user level does not change.
  @Test func aSessionChangeWithNoWorkingDirectoryIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "no-cwd-session")

    let set = try await fixture.set(
      .number(Number(Self.sessionTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.sessionLevel, cwd: nil)
    let clear = try await fixture.clear(
      SettingsGraphFixture.triggerKeyPath, level: SettingsGraphFixture.sessionLevel, cwd: nil)

    #expect(set.codes == [SettingsGraphError.missingWorkingDirectory.code])
    #expect(clear.codes == [SettingsGraphError.missingWorkingDirectory.code])
    #expect(try await fixture.store.value(at: SettingsGraphFixture.triggerKeyPath, cwd: nil) == nil)
  }

  /// A `set` on the user level with no working directory writes
  /// `<root>/config.yaml`, and its result is the user value.
  @Test func aUserSetWithNoWorkingDirectoryWritesTheUserFile() async throws {
    let fixture = try SettingsGraphFixture(label: "no-cwd-user-set")

    let reply = try await fixture.set(
      .number(Number(Self.userTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes.isEmpty)
    let result = try reply.object(SettingsGraphFixture.updateField)
    #expect(result["value"] as? Double == Self.userTrigger)
    #expect(result["level"] as? String == SettingsGraphFixture.userLevel)
    let text = try textOnDisk(at: ConfigCommandFixture.configURL(in: fixture.userRoot))
    #expect(
      try YAMLValue.parse(text).value(at: SettingsGraphFixture.triggerKeyPath)
        == .double(Self.userTrigger))
  }

  /// A `clear` on the user level with no working directory removes the key
  /// from `<root>/config.yaml`. No lower layer has the key, thus the result
  /// is `null`.
  @Test func aUserClearWithNoWorkingDirectoryRemovesTheUserValue() async throws {
    let fixture = try SettingsGraphFixture(label: "no-cwd-user-clear")
    try await fixture.store.set(
      .double(Self.userTrigger), at: SettingsGraphFixture.triggerKeyPath, level: .user,
      byChildRun: false)

    let reply = try await fixture.clear(
      SettingsGraphFixture.triggerKeyPath, level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes.isEmpty)
    #expect(reply.data?[SettingsGraphFixture.clearField] is NSNull)
    let text = try textOnDisk(at: ConfigCommandFixture.configURL(in: fixture.userRoot))
    #expect(try YAMLValue.parse(text).value(at: SettingsGraphFixture.triggerKeyPath) == nil)
  }

  /// A query with no working directory gives the user level over the
  /// builtin layer. The session level of a folder does not apply.
  @Test func aQueryWithNoWorkingDirectoryReadsTheUserLevel() async throws {
    let fixture = try SettingsGraphFixture(label: "no-cwd-query")
    try await fixture.store.set(
      .double(Self.userTrigger), at: SettingsGraphFixture.triggerKeyPath, level: .user,
      byChildRun: false)
    try await fixture.store.set(
      .double(Self.sessionTrigger), at: SettingsGraphFixture.triggerKeyPath,
      level: .session(fixture.firstDirectory), byChildRun: false)

    let user = try await fixture.setting(SettingsGraphFixture.triggerKeyPath, cwd: nil).object(
      "setting")
    let builtin = try await fixture.setting(["tools", "mcp"], cwd: nil).object("setting")

    #expect(user["value"] as? Double == Self.userTrigger)
    #expect(user["level"] as? String == SettingsGraphFixture.userLevel)
    #expect(builtin["level"] as? String == SettingsGraphFixture.builtinLayer)
  }

  // MARK: - Secrets

  /// A literal value for a secret key is refused with a correction that
  /// asks for a `keychain:` reference, and the response does not hold the
  /// value.
  @Test func aLiteralValueForASecretKeyIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-literal")

    let reply = try await fixture.set(
      .string(Self.literalKey), at: SettingsGraphFixture.tavilyKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)

    #expect(reply.codes == [SettingsGraphError.secretNeedsReference(keyPath: "").code])
    #expect(reply.corrections.first?.contains(ConfiguredSecret.referencePrefix) == true)
    #expect(!reply.text.contains(Self.literalKey))
    let stored = try await fixture.store.value(
      at: SettingsGraphFixture.tavilyKeyPath, cwd: fixture.firstDirectory)
    #expect(stored == nil)
  }

  /// A literal secret inside the value of a whole section is refused too.
  @Test func aLiteralSecretInsideASectionIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-section")
    let web: Map = ["apiKeys": ["tavily": .string(Self.literalKey)]]

    let reply = try await fixture.set(
      web, at: SettingsGraphFixture.webKeyPath, level: SettingsGraphFixture.sessionLevel,
      cwd: fixture.firstDirectory)

    #expect(reply.codes == [SettingsGraphError.secretNeedsReference(keyPath: "").code])
    #expect(reply.corrections.first?.contains(SettingsGraphFixture.tavilyDottedKeyPath) == true)
    #expect(!reply.text.contains(Self.literalKey))
  }

  /// A literal header of an MCP server is refused, because a header carries
  /// a token.
  @Test func aLiteralHeaderOfAnMCPServerIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-header")
    let servers: Map = [
      [
        "name": "remote", "url": "https://example.com/mcp",
        "headers": ["Authorization": .string(Self.literalKey)],
      ]
    ]

    let reply = try await fixture.set(
      servers, at: ["tools", "mcp"], level: SettingsGraphFixture.userLevel,
      cwd: fixture.firstDirectory)

    #expect(reply.codes == [SettingsGraphError.secretNeedsReference(keyPath: "").code])
    #expect(reply.corrections.first?.contains("tools.mcp.remote.headers.Authorization") == true)
    #expect(!reply.text.contains(Self.literalKey))
  }

  /// A literal password of the cluster section is refused, for each of the
  /// three secret keys of the section (``ClusterConfiguration``).
  @Test(arguments: ClusterSecretCase.all)
  func aLiteralClusterSecretIsRefused(secret: ClusterSecretCase) async throws {
    let fixture = try SettingsGraphFixture(label: "secret-cluster-\(secret.key)")
    let keyPath = ["cluster", secret.key]

    let reply = try await fixture.set(
      .string(Self.literalKey), at: keyPath, level: SettingsGraphFixture.userLevel,
      cwd: fixture.firstDirectory)

    #expect(reply.codes == [SettingsGraphError.secretNeedsReference(keyPath: "").code])
    #expect(reply.corrections.first?.contains("cluster.\(secret.key)") == true)
    #expect(!reply.text.contains(Self.literalKey))
    #expect(try await fixture.store.value(at: keyPath, cwd: fixture.firstDirectory) == nil)
  }

  /// A literal password of the cluster section that a file holds does not
  /// go through the endpoint: the read of the section shows the redacted
  /// form, and the secret has no reference.
  @Test(arguments: ClusterSecretCase.all)
  func aLiteralClusterSecretOfAFileIsNotShown(secret: ClusterSecretCase) async throws {
    let fixture = try SettingsGraphFixture(label: "secret-cluster-file-\(secret.key)")
    try ConfigFileFixture.write(secret.yaml(literal: Self.literalKey), in: try fixture.userRoot)

    let reply = try await fixture.setting(["cluster"], cwd: fixture.firstDirectory)

    #expect(!reply.text.contains(Self.literalKey))
    let setting = try reply.object("setting")
    let cluster = setting["value"] as? [String: Any]
    #expect(cluster?[secret.key] as? String == ConfiguredSecret.redactedForm)
    let secrets = try #require(setting["secrets"] as? [[String: Any]])
    #expect(secrets.map { $0["keyPath"] as? String } == ["cluster.\(secret.key)"])
    #expect(secrets.first?["reference"] is NSNull)
  }

  /// A `keychain:` reference for a secret key is accepted, and the query
  /// gives the reference and tells that the secret store has an item.
  @Test func aReferenceIsAcceptedAndTheQueryTellsIfTheStoreHasAnItem() async throws {
    let fixture = try SettingsGraphFixture(
      label: "secret-reference", secrets: [Self.referenceName: Self.secretValue])

    let set = try await fixture.set(
      .string(Self.reference), at: SettingsGraphFixture.tavilyKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)
    let reply = try await fixture.setting(
      SettingsGraphFixture.tavilyKeyPath, cwd: fixture.firstDirectory)

    #expect(set.codes.isEmpty)
    let setting = try reply.object("setting")
    #expect(setting["value"] as? String == Self.reference)
    let secrets = try #require(setting["secrets"] as? [[String: Any]])
    #expect(secrets.count == 1)
    #expect(secrets.first?["keyPath"] as? String == SettingsGraphFixture.tavilyDottedKeyPath)
    #expect(secrets.first?["reference"] as? String == Self.referenceName)
    #expect(secrets.first?["hasValue"] as? Bool == true)
    #expect(!reply.text.contains(Self.secretValue))
    #expect(!set.text.contains(Self.secretValue))
  }

  /// A `null` for a secret key is accepted, the same as a read keeps it: a
  /// `null` clears the key and holds no secret value. The `value` argument
  /// is `JSON!`, thus the `null` comes inside a mapping. The query then
  /// gives `null`, and the secret has no reference and no value.
  @Test func aNullForASecretKeyIsAccepted() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-null")
    let tavily = try #require(SettingsGraphFixture.tavilyKeyPath.last)
    let apiKeys: Map = [tavily: .null]

    let set = try await fixture.set(
      apiKeys, at: Array(SettingsGraphFixture.tavilyKeyPath.dropLast()),
      level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)
    let reply = try await fixture.setting(
      SettingsGraphFixture.tavilyKeyPath, cwd: fixture.firstDirectory)

    #expect(set.codes.isEmpty)
    let setting = try reply.object("setting")
    #expect(setting["value"] is NSNull)
    let secrets = try #require(setting["secrets"] as? [[String: Any]])
    #expect(secrets.first?["keyPath"] as? String == SettingsGraphFixture.tavilyDottedKeyPath)
    #expect(secrets.first?["reference"] is NSNull)
    #expect(secrets.first?["hasValue"] as? Bool == false)
  }

  /// A reference whose item the secret store does not have gives
  /// `hasValue: false`.
  @Test func aReferenceWithNoItemHasNoValue() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-missing")
    try await fixture.store.set(
      .string(Self.reference), at: SettingsGraphFixture.tavilyKeyPath, level: .user,
      byChildRun: false)

    let reply = try await fixture.setting(
      SettingsGraphFixture.tavilyKeyPath, cwd: fixture.firstDirectory)

    let secrets = try #require(try reply.object("setting")["secrets"] as? [[String: Any]])
    #expect(secrets.first?["reference"] as? String == Self.referenceName)
    #expect(secrets.first?["hasValue"] as? Bool == false)
  }

  /// A literal secret that a file holds does not go through the endpoint:
  /// the value shows the redacted form, and the secret has no reference.
  @Test func aLiteralSecretOfAFileIsNotShown() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-file")
    try ConfigFileFixture.write(Self.literalYAML, in: try fixture.userRoot)

    let reply = try await fixture.setting(
      SettingsGraphFixture.webKeyPath, cwd: fixture.firstDirectory)

    #expect(!reply.text.contains(Self.literalKey))
    let setting = try reply.object("setting")
    let apiKeys = (setting["value"] as? [String: Any])?["apiKeys"] as? [String: Any]
    #expect(apiKeys?["tavily"] as? String == ConfiguredSecret.redactedForm)
    let secrets = try #require(setting["secrets"] as? [[String: Any]])
    #expect(secrets.first?["keyPath"] as? String == SettingsGraphFixture.tavilyDottedKeyPath)
    #expect(secrets.first?["reference"] is NSNull)
    #expect(secrets.first?["hasValue"] as? Bool == false)
  }

  // MARK: - The read after a change

  /// A `set` whose read after the change cannot read the secret store
  /// succeeds: the file holds the new reference, the result gives the
  /// reference with an unknown `hasValue` (`null`), and a warning tells
  /// that the read after the change was partial.
  @Test func aSetSucceedsWhenTheReadAfterTheChangeCannotReadASecret() async throws {
    let fixture = try SettingsGraphFixture(
      label: "read-back-set", secretStore: FailingSecretStore())

    let reply = try await fixture.set(
      .string(Self.reference), at: SettingsGraphFixture.tavilyKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)

    #expect(reply.codes.isEmpty)
    #expect(reply.warningCodes == [SettingsGraphResolver.readBackWarningCode])
    #expect(
      try textOnDisk(at: ConfigCommandFixture.configURL(in: try fixture.userRoot)).contains(
        Self.reference))
    let result = try reply.object(SettingsGraphFixture.updateField)
    #expect(result["value"] as? String == Self.reference)
    let secrets = try #require(result["secrets"] as? [[String: Any]])
    #expect(secrets.first?["reference"] as? String == Self.referenceName)
    #expect(secrets.first?["hasValue"] is NSNull)
  }

  /// A `clear` whose read after the change cannot read the secret store
  /// succeeds: the session file loses the key, the result gives the user
  /// reference with an unknown `hasValue` (`null`), and a warning tells
  /// that the read after the change was partial.
  @Test func aClearSucceedsWhenTheReadAfterTheChangeCannotReadASecret() async throws {
    let fixture = try SettingsGraphFixture(
      label: "read-back-clear", secretStore: FailingSecretStore())
    try await fixture.store.set(
      .string(Self.reference), at: SettingsGraphFixture.tavilyKeyPath, level: .user,
      byChildRun: false)
    try await fixture.store.set(
      .string(Self.sessionReference), at: SettingsGraphFixture.tavilyKeyPath,
      level: .session(fixture.firstDirectory), byChildRun: false)

    let reply = try await fixture.clear(
      SettingsGraphFixture.tavilyKeyPath, level: SettingsGraphFixture.sessionLevel,
      cwd: fixture.firstDirectory)

    #expect(reply.codes.isEmpty)
    #expect(reply.warningCodes == [SettingsGraphResolver.readBackWarningCode])
    let sessionFile = ConfigCommandFixture.configURL(
      in: try fixture.sessionRoot(of: fixture.firstDirectory))
    #expect(try !textOnDisk(at: sessionFile).contains(Self.sessionReference))
    let result = try reply.object(SettingsGraphFixture.clearField)
    #expect(result["level"] as? String == SettingsGraphFixture.userLevel)
    let secrets = try #require(result["secrets"] as? [[String: Any]])
    #expect(secrets.first?["reference"] as? String == Self.referenceName)
    #expect(secrets.first?["hasValue"] is NSNull)
  }

  /// A `set` whose read after the change cannot read a level file
  /// succeeds: the file holds the new value, the result is `null` because
  /// each part of it is unknown, and a warning tells that the read after
  /// the change failed.
  @Test func aSetSucceedsWhenTheReadAfterTheChangeCannotReadALevel() async throws {
    let fixture = try SettingsGraphFixture(label: "read-back-level")
    try ConfigFileFixture.write(
      Self.brokenYAML, in: try fixture.sessionRoot(of: fixture.firstDirectory))

    let reply = try await fixture.set(
      .number(Number(Self.userTrigger)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: fixture.firstDirectory)

    #expect(reply.codes.isEmpty)
    #expect(reply.warningCodes == [SettingsGraphResolver.readBackWarningCode])
    #expect(reply.data?[SettingsGraphFixture.updateField] is NSNull)
    let userFile = ConfigCommandFixture.configURL(in: try fixture.userRoot)
    #expect(try textOnDisk(at: userFile).contains("\(Self.userTrigger)"))
    let stored = try await fixture.store.value(
      at: SettingsGraphFixture.triggerKeyPath, cwd: fixture.secondDirectory)
    #expect(stored == SettingsValue(value: .double(Self.userTrigger), level: .user))
  }

  /// The `setting` query keeps its rule: a secret that the secret store
  /// cannot read is an error.
  @Test func aQueryFailsWhenItCannotReadASecret() async throws {
    let fixture = try SettingsGraphFixture(label: "read-query", secretStore: FailingSecretStore())
    try await fixture.store.set(
      .string(Self.reference), at: SettingsGraphFixture.tavilyKeyPath, level: .user,
      byChildRun: false)

    let reply = try await fixture.setting(
      SettingsGraphFixture.tavilyKeyPath, cwd: fixture.firstDirectory)

    #expect(reply.codes == [SettingsGraphError.unreadableSecret(reference: "").code])
    #expect(reply.warningCodes.isEmpty)
  }
}

/// One old name of the `settings` endpoint: a name that the endpoint rewrote
/// before the strict documents of Extras.
struct SettingsOldName: Sendable, CustomTestStringConvertible {
  /// Each old name: of the two mutations, of the subscription, and of the
  /// id and the working directory at each argument and each `input` field
  /// that has them. Each name hint of ``SettingsGraph/nameHints`` has a
  /// case here.
  static let all: [SettingsOldName] = [
    mutationNames, idNames, workingDirectoryNames,
    [
      SettingsOldName(
        from: "settingsChanges", to: "changes",
        document: "subscription { settingsChanges { cursor } }", isSubscription: true)
    ],
  ].flatMap { $0 }

  /// The old names of the id of a setting: its key path before step 5.
  private static let oldIDs = ["key", "keys", "keyPath"]

  /// The old names of the working directory.
  private static let oldWorkingDirectories = ["workingDirectory", "directory", "folder"]

  /// The old names of `updateSetting` and of `clearSetting`.
  private static let mutationNames: [SettingsOldName] =
    ["set", "setSetting", "update"].map { name in
      SettingsOldName(
        from: name, to: SettingsGraphFixture.updateField,
        document: SettingsGraphFixture.updateDocument(named: name))
    }
    + ["clear", "unset", "remove", "removeSetting"].map { name in
      SettingsOldName(
        from: name, to: SettingsGraphFixture.clearField,
        document: SettingsGraphFixture.clearDocument(named: name))
    }

  /// The old names of `id`: the argument of `setting`, and the `input`
  /// field of each mutation.
  private static let idNames: [SettingsOldName] = oldIDs.flatMap { name in
    [
      "query($id: ID!) { setting(\(name): $id) { level } }",
      """
      mutation($id: ID!, $value: JSON!, $level: SettingLevel!) {
        updateSetting(input: {\(name): $id, value: $value, level: $level}) { level }
      }
      """,
      """
      mutation($id: ID!, $level: SettingLevel!) {
        clearSetting(input: {\(name): $id, level: $level}) { level }
      }
      """,
    ].map { document in SettingsOldName(from: name, to: "id", document: document) }
  }

  /// The old names of `cwd`: the argument of `setting`, `problems`, `cursor`
  /// and `changes`, and the `input` field of each mutation.
  private static let workingDirectoryNames: [SettingsOldName] = oldWorkingDirectories.flatMap {
    name in
    [
      SettingsOldName(
        from: name, to: "cwd",
        document:
          "query($id: ID!, $cwd: String) { setting(id: $id, \(name): $cwd) { level } }"
      ),
      SettingsOldName(
        from: name, to: "cwd",
        document: "query($cwd: String) { problems(\(name): $cwd) { __typename } }"),
      SettingsOldName(
        from: name, to: "cwd", document: "query($cwd: String) { cursor(\(name): $cwd) }"),
      SettingsOldName(
        from: name, to: "cwd",
        document: "subscription($cwd: String) { changes(\(name): $cwd) { cursor } }",
        isSubscription: true),
      SettingsOldName(
        from: name, to: "cwd",
        document: """
          mutation($id: ID!, $value: JSON!, $level: SettingLevel!, $cwd: String) {
            updateSetting(input: {id: $id, value: $value, level: $level, \(name): $cwd}) { level }
          }
          """),
      SettingsOldName(
        from: name, to: "cwd",
        document: """
          mutation($id: ID!, $level: SettingLevel!, $cwd: String) {
            clearSetting(input: {id: $id, level: $level, \(name): $cwd}) { level }
          }
          """),
    ]
  }

  /// The old name.
  let from: String

  /// The name of the schema.
  let to: String

  /// The document that uses the old name.
  let document: String

  /// `true` for a subscription document.
  var isSubscription = false

  /// The old name and its document, for the report of the test.
  var testDescription: String { "\(from): \(document)" }

  /// Runs the document with each variable that it declares: a variable that
  /// a document does not use fails validation.
  ///
  /// - Parameters:
  ///   - fixture: The endpoint.
  ///   - variables: The variables of the test.
  /// - Returns: The reply, or the first reply of a subscription.
  func run(in fixture: SettingsGraphFixture, variables: [String: Map]) async throws
    -> GraphQLReply
  {
    let declared = variables.filter { document.contains("$\($0.key)") }
    if isSubscription {
      var events = try await fixture.graph.subscribe(
        query: document, variables: declared, operationName: nil, viewer: nil
      ).makeAsyncIterator()
      return try GraphQLReply(try #require(try await events.next()))
    }
    return try await fixture.run(document, variables: declared)
  }
}

/// One secret key of the `cluster` section, with a valid `cluster` section
/// that holds it: a password login (`user`, `password`), or an SSH login
/// (`adminPassword`, `sshKeyPassphrase` with its `sshKey`).
struct ClusterSecretCase: Sendable, CustomTestStringConvertible {
  /// Each secret key of the section.
  static let all = [
    ClusterSecretCase(key: "password", otherLines: ["user: admin"]),
    ClusterSecretCase(key: "adminPassword", otherLines: []),
    ClusterSecretCase(key: "sshKeyPassphrase", otherLines: ["sshKey: /nonexistent/id_ed25519"]),
  ]

  /// The secret key.
  let key: String

  /// The other lines of the section, with no indent.
  let otherLines: [String]

  /// The name of the case in the test report.
  var testDescription: String { key }

  /// A user `config.yaml` whose secret key holds a literal.
  ///
  /// - Parameter literal: The literal value.
  /// - Returns: The text of the file.
  func yaml(literal: String) -> String {
    (["cluster:"] + (otherLines + ["\(key): \(literal)"]).map { "  \($0)" })
      .joined(separator: "\n") + "\n"
  }
}

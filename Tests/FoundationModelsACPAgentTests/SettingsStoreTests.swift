import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// `SettingsStore` (ACPA-17, D100(f)): one settings object in memory for
/// each level, a flush of the level to its `config.yaml` after each `set` and
/// `clear`, and a reload when a `config.yaml` changes from outside.
///
/// Each test uses temporary folders from ``SettingsFoldersFixture`` and
/// ``makeResolvedDirectory(label:)``, and an ``InMemorySecretStore``. Thus no
/// test reads the real home directory or the real Keychain.
@Suite struct SettingsStoreTests {
  // MARK: - Constants

  /// The key path of `compaction.trigger`.
  private static let triggerKeyPath = ["compaction", "trigger"]

  /// The key path of `tools.mcp`, which only the builtin file sets in these
  /// tests.
  private static let builtinKeyPath = ["tools", "mcp"]


  /// The dotted form of ``triggerKeyPath``, as the sources give it.
  private static let triggerSourceKey = "compaction.trigger"

  /// The value of `compaction.trigger` that the user level sets.
  private static let userTrigger = 0.7

  /// The value of `compaction.trigger` that a session level sets.
  private static let sessionTrigger = 0.9

  /// The value of `compaction.trigger` that an outside write sets.
  private static let outsideTrigger = 0.8

  /// A value of `compaction.trigger` that does not decode.
  private static let badTrigger = "loud"

  /// A key that the `compaction` section does not decode.
  private static let unknownCompactionKey = "bogus"

  /// The reference name of the Tavily key: the own item of the key (card
  /// ^42v3rrv).
  private static let referenceName = "web-tavily"

  /// The value that the secret store holds for ``referenceName``.
  private static let secretValue = "settings-store-secret-5e19c3"

  /// A user `config.yaml` with the Tavily key as a `keychain:` reference.
  private static let referenceYAML =
    "tools:\n  web:\n    apiKeys:\n      tavily: keychain:\(referenceName)\n"

  /// A user `config.yaml` that sets `compaction.trigger` to ``userTrigger``.
  private static let userTriggerYAML = "compaction:\n  trigger: \(userTrigger)\n"

  /// A session `config.yaml` that sets `compaction.trigger` to
  /// ``sessionTrigger``.
  private static let sessionTriggerYAML = "compaction:\n  trigger: \(sessionTrigger)\n"

  /// A session `config.yaml` that sets `compaction.trigger` to
  /// ``outsideTrigger``.
  private static let outsideTriggerYAML = "compaction:\n  trigger: \(outsideTrigger)\n"

  /// The environment variable that the template tests render. Each
  /// process environment has it.
  private static let templateVariable = "HOME"

  /// A template expression of ``templateVariable``.
  private static let templateExpression = "{{ \(templateVariable) }}"

  /// A user `config.yaml` whose Tavily key is a template expression.
  private static let expressionYAML =
    "tools:\n  web:\n    apiKeys:\n      tavily: \"\(templateExpression)\"\n"

  /// A user `config.yaml` that sets `compaction.trigger` inside a block tag.
  private static let blockYAML =
    "{% if \(templateVariable) %}\ncompaction:\n  trigger: \(userTrigger)\n{% endif %}\n"

  /// A text of a file that must not go into a load error, as a secret
  /// value must not.
  private static let hiddenText = "hidden-file-text-4b7e"

  /// A session `config.yaml` that does not parse: its second line holds
  /// ``hiddenText`` and a second mapping value.
  private static let badYAML = "compaction:\n  trigger: \(hiddenText): x\n"

  /// The line of ``badYAML`` that the parser names.
  private static let badYAMLLine = 2

  /// A part of the message of the parser for ``badYAML``.
  private static let badYAMLProblem = "mapping values are not allowed"

  /// The full message of the parser for ``badYAML`` with no line of the
  /// parsed text, as a refused `set` and a load error give it.
  private static let badYAMLMessage =
    "2:33: error: scanner: mapping values are not allowed in this context:"

  /// A session `config.yaml` with a tag that the render refuses. The name
  /// of the tag is ``hiddenText``.
  private static let unrenderableYAML = "{% \(hiddenText) %}\ncompaction:\n  trigger: 0.5\n"

  // MARK: - Fixture

  /// A store over a temporary custom home, and two temporary
  /// working directories. ``SettingsStoreSecretFlushTests`` uses it too.
  struct Fixture {
    /// The settings folders of the store.
    let settingsFolders: SettingsFolders

    /// The store.
    let store: SettingsStore

    /// The working directory of the first session.
    let firstDirectory: URL

    /// The working directory of the second session.
    let secondDirectory: URL

    /// Makes the folders and the store.
    ///
    /// - Parameters:
    ///   - label: The prefix that names the test.
    ///   - secretStore: The secret store of the store.
    /// - Throws: `DotfolderNameError` when the dotfolder name is refused.
    init(label: String, secretStore: InMemorySecretStore = InMemorySecretStore()) throws {
      settingsFolders = try SettingsFoldersFixture.make(label: "SettingsStoreTests-\(label)")
      store = SettingsStore(
        settingsFolders: settingsFolders, secretStore: secretStore, defaultProfile: .profile("small"))
      firstDirectory = makeResolvedDirectory(label: "SettingsStoreTests-\(label)-first")
      secondDirectory = makeResolvedDirectory(label: "SettingsStoreTests-\(label)-second")
    }

    /// The folder of the user level, from the settings folders.
    var userRoot: URL {
      get throws {
        try #require(
          SettingsFoldersFixture.layerRoot(
            of: .user, in: settingsFolders, workingDirectory: firstDirectory))
      }
    }

    /// The folder of the session level of `workingDirectory`, from the
    /// settings folders.
    ///
    /// - Parameter workingDirectory: The working directory of the session.
    /// - Returns: The folder.
    /// - Throws: A failed requirement when the stack has no project layer.
    func sessionRoot(of workingDirectory: URL) throws -> URL {
      try #require(
        SettingsFoldersFixture.layerRoot(
          of: .project, in: settingsFolders, workingDirectory: workingDirectory))
    }

    /// The `compaction.trigger` of the merged settings of `workingDirectory`.
    ///
    /// - Parameter workingDirectory: The working directory of the session.
    /// - Returns: The value.
    /// - Throws: What the merge throws.
    func mergedTrigger(for workingDirectory: URL) async throws -> Double {
      try await store.merged(for: workingDirectory).configuration.compaction.trigger
    }

    /// The `compaction.trigger` that a fresh `ConfigurationLoader` reads
    /// from the files of `workingDirectory`.
    ///
    /// - Parameter workingDirectory: The working directory of the session.
    /// - Returns: The value.
    /// - Throws: What the load throws.
    func loadedTrigger(for workingDirectory: URL) throws -> Double {
      try ConfigurationLoader(
        settingsFolders: settingsFolders, workingDirectory: workingDirectory,
        secretStore: InMemorySecretStore()
      ).load().configuration.compaction.trigger
    }
  }

  // MARK: - set and clear

  /// A `set` on the user level changes the merged value for each working
  /// The store writes no slot model and no decision context (ACPA-21): a
  /// set of a key that `profile` no longer has is an error, and the user
  /// file does not change. A clear of such a key works, so a user can
  /// The store writes no transcript location and no recording level
  /// (D187): a set in the section `transcripts` or `recording` is an
  /// error, and a clear works.
  @Test func aSetOfARetiredTranscriptsKeyIsRefused() async throws {
    let fixture = try Fixture(label: "retired-transcripts")

    await #expect(throws: SettingsStoreError.retiredKey(keyPath: "transcripts")) {
      try await fixture.store.set(
        .string("home"), at: ["transcripts", "location"], level: .user)
    }
    await #expect(throws: SettingsStoreError.retiredKey(keyPath: "recording")) {
      try await fixture.store.set(
        .string("off"), at: ["recording", "level"], level: .user)
    }
    try await fixture.store.clear(
      at: ["recording", "level"], level: .user)
  }

  /// remove it from an old file.
  @Test func aSetOfARetiredProfileKeyIsRefused() async throws {
    let fixture = try Fixture(label: "retired-set")

    await #expect(
      throws: SettingsStoreError.retiredKey(keyPath: "profile.standard")
    ) {
      try await fixture.store.set(
        .array([.string("org/model")]), at: ["profile", "standard"], level: .user)
    }
    try await fixture.store.clear(
      at: ["profile", "decisionContext"], level: .user)

    let userFile = ConfigCommandFixture.configURL(in: try fixture.userRoot)
    #expect(!FileManager.default.fileExists(atPath: userFile.path))
  }

  /// A set of the old `profile.preset` key is refused: a profile is
  /// selected with the scalar key `profile`.
  @Test func aSetOfTheOldPresetKeyIsRefused() async throws {
    let fixture = try Fixture(label: "retired-preset")

    await #expect(throws: SettingsStoreError.retiredKey(keyPath: "profile.preset")) {
      try await fixture.store.set(
        .string("small"), at: ["profile", "preset"], level: .user)
    }
  }

  /// A set of `profile` to the name of a profile selects it.
  @Test func aSetOfTheProfileNameSelectsIt() async throws {
    let fixture = try Fixture(label: "profile-name")

    try await fixture.store.set(
      .string("small"), at: ["profile"], level: .user)

    #expect(try await fixture.store.merged(for: fixture.firstDirectory).configuration.profile.name == "small")
  }

  /// A store that was made with no default profile has the choice that the host gives later, and
  /// its loaders have it.
  @Test func aDefaultProfileChosenAfterTheStoreIsMadeReachesItsLoaders() throws {
    let folders = try SettingsFoldersFixture.make(label: "SettingsStoreTests-choose-fallback")
    let store = SettingsStore(settingsFolders: folders, secretStore: InMemorySecretStore())

    store.chooseDefaultProfile(.profile("small"))

    #expect(
      store.makeConfigurationLoader(
        workingDirectory: makeResolvedDirectory(label: "SettingsStoreTests-choose-fallback-cwd")
      ).defaultProfile == .profile("small"))
  }

  /// A set of `profile` to a name that no layer has is refused, also when
  /// a load of that name gives a warning and the fallback profile.
  @Test func aSetOfAnUnknownProfileNameIsRefused() async throws {
    let fixture = try Fixture(label: "profile-unknown")

    await #expect(
      throws: ProfileStoreError.unknownProfile(
        name: Self.unknownProfileName, available: ProfileMarketplaceFixture.profileNames)
    ) {
      try await fixture.store.set(
        .string(Self.unknownProfileName), at: ["profile"], level: .user)
    }
  }

  /// A user `config.yaml` whose `profile` names no profile merges with
  /// the fallback profile.
  @Test func anUnknownProfileNameOnDiskMergesWithTheFallback() async throws {
    let fixture = try Fixture(label: "profile-unknown-disk")
    try Self.writeUnknownProfile(in: fixture)

    let merged = try await fixture.store.merged(for: fixture.firstDirectory)

    #expect(merged.configuration.profile.definition?.name == "small")
  }

  /// A set of an other key works when the user `config.yaml` names no
  /// profile: the load of that file gives a warning, and no error.
  @Test func aSetOfAnOtherKeyWorksOverAnUnknownProfileName() async throws {
    let fixture = try Fixture(label: "profile-unknown-other")
    try Self.writeUnknownProfile(in: fixture)

    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)

    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.userTrigger)
  }

  /// A `profile` name that no layer has.
  private static let unknownProfileName = "nosuch"

  /// Writes a user `config.yaml` whose `profile` is
  /// ``unknownProfileName``.
  ///
  /// - Parameter fixture: The fixture.
  /// - Throws: The error of the write.
  private static func writeUnknownProfile(in fixture: Fixture) throws {
    let root = try fixture.userRoot
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try "profile: \(unknownProfileName)\n".write(
      to: root.appendingPathComponent(ConfigurationLoader.configFileName),
      atomically: true, encoding: .utf8)
  }

  /// directory that does not set the key, and writes `<user>/config.yaml`.
  @Test func aUserSetChangesEachSessionAndWritesTheUserFile() async throws {
    let fixture = try Fixture(label: "user-set")

    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)

    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.userTrigger)
    #expect(try await fixture.mergedTrigger(for: fixture.secondDirectory) == Self.userTrigger)
    let userFile = ConfigCommandFixture.configURL(in: try fixture.userRoot)
    #expect(FileManager.default.fileExists(atPath: userFile.path))
    #expect(try fixture.loadedTrigger(for: fixture.secondDirectory) == Self.userTrigger)
  }

  /// A `set` on a session level wins over the user level for that working
  /// directory only, and writes the `config.yaml` of that session folder.
  @Test func aSessionSetWinsForItsDirectoryOnly() async throws {
    let fixture = try Fixture(label: "session-set")
    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)

    try await fixture.store.set(
      .double(Self.sessionTrigger), at: Self.triggerKeyPath,
      level: .session(fixture.firstDirectory))

    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.sessionTrigger)
    #expect(try await fixture.mergedTrigger(for: fixture.secondDirectory) == Self.userTrigger)
    let merged = try await fixture.store.merged(for: fixture.firstDirectory)
    #expect(merged.sources[Self.triggerSourceKey] == .project)
    let sessionFile = ConfigCommandFixture.configURL(
      in: try fixture.sessionRoot(of: fixture.firstDirectory))
    #expect(FileManager.default.fileExists(atPath: sessionFile.path))
    let otherFile = ConfigCommandFixture.configURL(
      in: try fixture.sessionRoot(of: fixture.secondDirectory))
    #expect(!FileManager.default.fileExists(atPath: otherFile.path))
    #expect(try fixture.loadedTrigger(for: fixture.firstDirectory) == Self.sessionTrigger)
  }

  /// A `clear` on the session level makes the user value apply again, in
  /// memory and in the files.
  @Test func aSessionClearRestoresTheUserValue() async throws {
    let fixture = try Fixture(label: "session-clear")
    let session = SettingsLevel.session(fixture.firstDirectory)
    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)
    try await fixture.store.set(
      .double(Self.sessionTrigger), at: Self.triggerKeyPath, level: session)

    try await fixture.store.clear(at: Self.triggerKeyPath, level: session)

    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.userTrigger)
    let merged = try await fixture.store.merged(for: fixture.firstDirectory)
    #expect(merged.sources[Self.triggerSourceKey] == .user)
    #expect(try fixture.loadedTrigger(for: fixture.firstDirectory) == Self.userTrigger)
  }

  /// A value that does not decode is refused, and the file and the merged
  /// value do not change.
  @Test func aChangeThatDoesNotDecodeIsRefused() async throws {
    let fixture = try Fixture(label: "refused")
    let userRoot = try fixture.userRoot
    try ConfigFileFixture.write(Self.userTriggerYAML, in: userRoot)

    await #expect(throws: YAMLValueDecodingError.self) {
      try await fixture.store.set(
        .string(Self.badTrigger), at: Self.triggerKeyPath, level: .user)
    }

    #expect(
      try textOnDisk(at: ConfigCommandFixture.configURL(in: userRoot)) == Self.userTriggerYAML)
    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.userTrigger)
  }

  /// A key that its section does not decode is refused with the schema
  /// error, and the file does not change.
  @Test func anUnknownKeyIsRefused() async throws {
    let fixture = try Fixture(label: "unknown-key")
    let sessionRoot = try fixture.sessionRoot(of: fixture.firstDirectory)
    try ConfigFileFixture.write(Self.sessionTriggerYAML, in: sessionRoot)

    await #expect(
      throws: ConfigurationError.unknownKey(section: "compaction", key: Self.unknownCompactionKey)
    ) {
      try await fixture.store.set(
        .bool(true), at: ["compaction", Self.unknownCompactionKey],
        level: .session(fixture.firstDirectory))
    }

    #expect(
      try textOnDisk(at: ConfigCommandFixture.configURL(in: sessionRoot)) == Self.sessionTriggerYAML
    )
  }

  /// A `keychain:` reference in a level file stays a reference after a
  /// flush, and the flush writes no value from the secret store.
  @Test func aFlushKeepsEachSecretReference() async throws {
    let fixture = try Fixture(
      label: "secret", secretStore: InMemorySecretStore([Self.referenceName: Self.secretValue]))
    let userRoot = try fixture.userRoot
    try ConfigFileFixture.write(Self.referenceYAML, in: userRoot)

    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)

    let text = try textOnDisk(at: ConfigCommandFixture.configURL(in: userRoot))
    #expect(text.contains("keychain:\(Self.referenceName)"))
    #expect(!text.contains(Self.secretValue))
    let merged = try await fixture.store.merged(for: fixture.firstDirectory)
    let options = try #require(merged.configuration.tools.web.mountedOptions)
    #expect(options.apiKeys[.tavily]?.reference == Self.referenceName)
  }

  /// A template expression on another key stays an expression after a
  /// flush, and the flush writes no rendered value of it.
  @Test func aFlushKeepsEachTemplateExpression() async throws {
    let renderedValue = try #require(ProcessInfo.processInfo.environment[Self.templateVariable])
    let fixture = try Fixture(label: "template")
    let userRoot = try fixture.userRoot
    try ConfigFileFixture.write(Self.expressionYAML, in: userRoot)

    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)

    let text = try textOnDisk(at: ConfigCommandFixture.configURL(in: userRoot))
    #expect(text.contains(Self.templateExpression))
    #expect(!text.contains(renderedValue))
    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.userTrigger)
    #expect(try fixture.loadedTrigger(for: fixture.firstDirectory) == Self.userTrigger)
  }

  /// A change of a level whose file holds a block tag is refused with an
  /// error that names the key path, because a write cannot keep the
  /// block, and the file does not change.
  @Test func aChangeUnderABlockTagIsRefused() async throws {
    let fixture = try Fixture(label: "block")
    let userRoot = try fixture.userRoot
    try ConfigFileFixture.write(Self.blockYAML, in: userRoot)

    await #expect(throws: SettingsTemplateError.unkeptTemplate(keyPath: Self.triggerSourceKey)) {
      try await fixture.store.set(
        .double(Self.sessionTrigger), at: Self.triggerKeyPath, level: .user)
    }

    #expect(try textOnDisk(at: ConfigCommandFixture.configURL(in: userRoot)) == Self.blockYAML)
    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.userTrigger)
  }

  /// A `set` of a level whose file does not parse is refused with the
  /// parse error. The message of the error names the file and the line,
  /// and gives the message of the parser with no line of the parsed text,
  /// because a rendered line can hold a secret value.
  @Test func aSetRefusedForAParseErrorGivesNoLineOfTheFile() async throws {
    let fixture = try Fixture(label: "set-parse-error")
    let sessionRoot = try fixture.sessionRoot(of: fixture.firstDirectory)
    try ConfigFileFixture.write(Self.badYAML, in: sessionRoot)
    let file = ConfigCommandFixture.configURL(in: sessionRoot)

    let error = await #expect(throws: LayeredYAMLDocumentError.self) {
      try await fixture.store.set(
        .double(Self.sessionTrigger), at: Self.triggerKeyPath,
        level: .session(fixture.firstDirectory))
    }

    let expected =
      "layered YAML document: malformed YAML at \(file.path):\(Self.badYAMLLine): "
      + Self.badYAMLMessage
    #expect(error?.description == expected)
  }

  // MARK: - value

  /// `value(at:cwd:)` gives the merged value of a key and the level that
  /// set it: the session level, the user level, or the builtin layer.
  @Test func aValueNamesTheLevelThatSetIt() async throws {
    let fixture = try Fixture(label: "value")
    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)
    try await fixture.store.set(
      .double(Self.sessionTrigger), at: Self.triggerKeyPath,
      level: .session(fixture.firstDirectory))

    let sessionValue = try await fixture.store.value(
      at: Self.triggerKeyPath, cwd: fixture.firstDirectory)
    let userValue = try await fixture.store.value(
      at: Self.triggerKeyPath, cwd: fixture.secondDirectory)
    let builtinValue = try await fixture.store.value(
      at: Self.builtinKeyPath, cwd: fixture.firstDirectory)

    #expect(sessionValue == SettingsValue(value: .double(Self.sessionTrigger), level: .project))
    #expect(userValue == SettingsValue(value: .double(Self.userTrigger), level: .user))
    #expect(builtinValue == SettingsValue(value: .array([]), level: .builtin))
  }

  /// `value(at:cwd:)` with no working directory gives the user level over
  /// the builtin layer. No session level applies.
  @Test func aValueWithNoWorkingDirectoryReadsTheUserLevel() async throws {
    let fixture = try Fixture(label: "value-user")
    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)
    try await fixture.store.set(
      .double(Self.sessionTrigger), at: Self.triggerKeyPath,
      level: .session(fixture.firstDirectory))

    let userValue = try await fixture.store.value(at: Self.triggerKeyPath, cwd: nil)
    let builtinValue = try await fixture.store.value(at: Self.builtinKeyPath, cwd: nil)

    #expect(userValue == SettingsValue(value: .double(Self.userTrigger), level: .user))
    #expect(builtinValue == SettingsValue(value: .array([]), level: .builtin))
  }

  // MARK: - Changes

  /// A `set` sends one change that names its level and its key path.
  @Test func aSetSendsOneChange() async throws {
    let fixture = try Fixture(label: "set-change")
    var changes = fixture.store.changes().makeAsyncIterator()

    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)

    #expect(
      await changes.nextWithDeadline("the next element of changes")
        == SettingsChange(level: .user, keyPath: Self.triggerKeyPath))
  }

  /// Writes ``sessionTriggerYAML`` to the session file of the first
  /// directory, follows and reads it, starts a change stream of the store, writes `text`
  /// to the file from outside, and reads the change of that write: one
  /// change with no key path for the session level
  /// (``OutsideSettingsWrite/write(_:over:in:expecting:sourceLocation:openChanges:nextChange:)``).
  ///
  /// - Parameters:
  ///   - text: The new text of the file.
  ///   - fixture: The fixture of the test.
  /// - Returns: The change stream after the change of the write.
  /// - Throws: What the writes and the read throw.
  private static func writeOutside(_ text: String, in fixture: Fixture) async throws
    -> AsyncStream<SettingsChange>.AsyncIterator
  {
    try await OutsideSettingsWrite.write(
      text, over: Self.sessionTriggerYAML, in: try fixture.sessionRoot(of: fixture.firstDirectory),
      expecting: SettingsChange(level: .session(fixture.firstDirectory), keyPath: nil)
    ) {
      // The store watches a session level only while a follower follows it (card `^dbhyex5`).
      try await fixture.store.startWatching(cwd: fixture.firstDirectory)
      _ = try await fixture.store.merged(for: fixture.firstDirectory)
      return fixture.store.changes().makeAsyncIterator()
    } nextChange: { changes in
      await changes.nextWithDeadline("the next element of changes")
    }
  }

  /// An outside write to a `config.yaml` that the store follows updates the
  /// merged value and sends one change. The next change is the change of
  /// a later `set`, thus the outside write sent no second change.
  @Test func anOutsideWriteReloadsTheLevel() async throws {
    let fixture = try Fixture(label: "outside")

    var changes = try await Self.writeOutside(Self.outsideTriggerYAML, in: fixture)

    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.outsideTrigger)
    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)
    #expect(
      await changes.nextWithDeadline("the next element of changes")
        == SettingsChange(level: .user, keyPath: Self.triggerKeyPath))
  }

  // MARK: - Load errors

  /// The one load error of the levels of the first directory.
  ///
  /// - Parameter fixture: The fixture of the test.
  /// - Returns: The load error.
  /// - Throws: A failed requirement when the levels do not have exactly one
  ///   load error.
  private static func onlyLoadError(in fixture: Fixture) async throws -> SettingsLoadError {
    let errors = try await fixture.store.loadErrors(cwd: fixture.firstDirectory)
    try #require(errors.count == 1, "the load errors are \(errors)")
    return try #require(errors.first)
  }

  /// An outside write that does not parse keeps the last good values.
  @Test func aBadOutsideWriteKeepsTheLastGoodValues() async throws {
    let fixture = try Fixture(label: "bad-keeps")

    _ = try await Self.writeOutside(Self.badYAML, in: fixture)

    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.sessionTrigger)
  }

  /// An outside write that does not parse gives a load error that names the
  /// file of the level and the line of the parse error.
  @Test func aBadOutsideWriteGivesTheFileAndTheLine() async throws {
    let fixture = try Fixture(label: "bad-place")
    let file = ConfigCommandFixture.configURL(
      in: try fixture.sessionRoot(of: fixture.firstDirectory))

    _ = try await Self.writeOutside(Self.badYAML, in: fixture)

    let error = try await Self.onlyLoadError(in: fixture)
    #expect(error.level == .session(fixture.firstDirectory))
    #expect(error.path == file.path)
    #expect(error.line == Self.badYAMLLine)
  }

  /// The load error of a parse error gives the message of the parser.
  @Test func aBadOutsideWriteGivesTheParserMessage() async throws {
    let fixture = try Fixture(label: "bad-message")

    _ = try await Self.writeOutside(Self.badYAML, in: fixture)

    #expect(try await Self.onlyLoadError(in: fixture).message.contains(Self.badYAMLProblem))
  }

  /// The load error of a parse error holds no text of the file, because
  /// the file can hold a secret.
  @Test func aParseErrorHoldsNoTextOfTheFile() async throws {
    let fixture = try Fixture(label: "bad-hidden")

    _ = try await Self.writeOutside(Self.badYAML, in: fixture)

    #expect(!(try await Self.onlyLoadError(in: fixture).message.contains(Self.hiddenText)))
  }

  /// The load error of a render error holds no text of the file.
  @Test func aRenderErrorHoldsNoTextOfTheFile() async throws {
    let fixture = try Fixture(label: "render-hidden")

    _ = try await Self.writeOutside(Self.unrenderableYAML, in: fixture)

    #expect(!(try await Self.onlyLoadError(in: fixture).message.contains(Self.hiddenText)))
  }

  /// A second read of the same bad text sends no second change: the next
  /// change is the change of a later `set`.
  @Test func theSameBadTextAgainSendsNoChange() async throws {
    let fixture = try Fixture(label: "bad-again")
    let sessionRoot = try fixture.sessionRoot(of: fixture.firstDirectory)
    var changes = try await Self.writeOutside(Self.badYAML, in: fixture)

    try ConfigFileFixture.write(Self.badYAML, in: sessionRoot)
    await fixture.store.reload(ConfigCommandFixture.configURL(in: sessionRoot))

    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)
    #expect(
      await changes.nextWithDeadline("the next element of changes")
        == SettingsChange(level: .user, keyPath: Self.triggerKeyPath))
  }

  /// A good outside write after a bad one clears the load error.
  @Test func aGoodWriteClearsTheLoadError() async throws {
    let fixture = try Fixture(label: "good-clears")
    let sessionRoot = try fixture.sessionRoot(of: fixture.firstDirectory)
    var changes = try await Self.writeOutside(Self.badYAML, in: fixture)

    try ConfigFileFixture.write(Self.outsideTriggerYAML, in: sessionRoot)

    #expect(
      await changes.nextWithDeadline("the next element of changes")
        == SettingsChange(level: .session(fixture.firstDirectory), keyPath: nil))
    #expect(try await fixture.store.loadErrors(cwd: fixture.firstDirectory).isEmpty)
  }

  /// A good outside write after a bad one gives its new values.
  @Test func aGoodWriteAfterABadWriteGivesTheNewValues() async throws {
    let fixture = try Fixture(label: "good-values")
    let sessionRoot = try fixture.sessionRoot(of: fixture.firstDirectory)
    var changes = try await Self.writeOutside(Self.badYAML, in: fixture)

    try ConfigFileFixture.write(Self.outsideTriggerYAML, in: sessionRoot)

    _ = await changes.nextWithDeadline("the next element of changes")
    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.outsideTrigger)
  }

  /// An outside write of the last good text after a bad write clears the
  /// load error and sends one change, also when the text is the text that
  /// the store has.
  @Test func theLastGoodTextAgainClearsTheLoadError() async throws {
    let fixture = try Fixture(label: "good-again")
    let sessionRoot = try fixture.sessionRoot(of: fixture.firstDirectory)
    var changes = try await Self.writeOutside(Self.badYAML, in: fixture)

    try ConfigFileFixture.write(Self.sessionTriggerYAML, in: sessionRoot)

    #expect(
      await changes.nextWithDeadline("the next element of changes")
        == SettingsChange(level: .session(fixture.firstDirectory), keyPath: nil))
    #expect(try await fixture.store.loadErrors(cwd: fixture.firstDirectory).isEmpty)
  }

  /// A `set` of the level after a bad write writes a good file, thus it
  /// clears the load error.
  @Test func aSetAfterABadWriteClearsTheLoadError() async throws {
    let fixture = try Fixture(label: "set-clears")
    _ = try await Self.writeOutside(Self.badYAML, in: fixture)

    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .session(fixture.firstDirectory))

    #expect(try await fixture.store.loadErrors(cwd: fixture.firstDirectory).isEmpty)
  }

  /// A `set` that clears a load error sends its own change, then one change
  /// with no key path for the clear.
  @Test func aSetThatClearsTheLoadErrorSendsTheClear() async throws {
    let fixture = try Fixture(label: "set-clear-change")
    let session = SettingsLevel.session(fixture.firstDirectory)
    var changes = try await Self.writeOutside(Self.badYAML, in: fixture)

    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: session)

    #expect(
      await changes.nextWithDeadline("the next element of changes")
        == SettingsChange(level: session, keyPath: Self.triggerKeyPath))
    #expect(
      await changes.nextWithDeadline("the next element of changes")
        == SettingsChange(level: session, keyPath: nil))
  }

  // MARK: - Stop

  /// `stopWatching()` ends each open `changes()` stream.
  @Test func aStopEndsEachChangeStream() async throws {
    let fixture = try Fixture(label: "stop-stream")
    var changes = fixture.store.changes().makeAsyncIterator()

    await fixture.store.stopWatching()

    #expect(await changes.nextWithDeadline("the next element of changes") == nil)
  }

  /// After `stopWatching()`, the store watches no folder of a level, so an
  /// outside write sends no change, and the next read gives the new text of
  /// the file, because the store forgot the level. The next change of the
  /// stopped store is the change of a later `set`.
  ///
  /// The case reads the state of the store after the stop: no folder of the
  /// session level is watched. It does not wait for a change that a level
  /// with no follower cannot give (a wait with no end).
  @Test func aStopForgetsEachLevel() async throws {
    let fixture = try Fixture(label: "stop-outside")
    let sessionRoot = try fixture.sessionRoot(of: fixture.firstDirectory)
    try ConfigFileFixture.write(Self.sessionTriggerYAML, in: sessionRoot)
    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.sessionTrigger)
    await fixture.store.stopWatching()
    var changes = fixture.store.changes().makeAsyncIterator()

    try ConfigFileFixture.write(Self.outsideTriggerYAML, in: sessionRoot)

    #expect(await !fixture.store.watchesLevel(of: fixture.firstDirectory))
    #expect(HarnessRegistry.watchedFolders(under: [sessionRoot]).isEmpty)
    try await fixture.store.set(
      .double(Self.userTrigger), at: Self.triggerKeyPath, level: .user)
    #expect(
      await changes.nextWithDeadline("the next element of changes")
        == SettingsChange(level: .user, keyPath: Self.triggerKeyPath))
    #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.outsideTrigger)
  }

  /// After `stopWatching()`, `startWatching(cwd:)` reads the session level
  /// of `cwd` again and watches its file again, thus an outside write
  /// sends a change again.
  @Test func aStartAfterAStopWatchesAgain() async throws {
    let fixture = try Fixture(label: "start-again")

    _ = try await OutsideSettingsWrite.write(
      Self.outsideTriggerYAML, over: Self.sessionTriggerYAML,
      in: try fixture.sessionRoot(of: fixture.firstDirectory),
      expecting: SettingsChange(level: .session(fixture.firstDirectory), keyPath: nil)
    ) {
      #expect(try await fixture.mergedTrigger(for: fixture.firstDirectory) == Self.sessionTrigger)
      await fixture.store.stopWatching()
      let changes = fixture.store.changes().makeAsyncIterator()
      try await fixture.store.startWatching(cwd: fixture.firstDirectory)
      return changes
    } nextChange: { changes in
      await changes.nextWithDeadline("the next element of changes")
    }
  }

  // MARK: - The level text

  /// The text of a level tree parses back to the same tree, for each kind
  /// of scalar, a list, a nested mapping, and a string with a line break.
  @Test func aLevelTextRoundTrips() throws {
    let tree = YAMLValue.dictionary([
      "section": .dictionary([
        "text": .string("first line\nsecond line\t\"quoted\" \\ end"),
        "reference": .string("keychain:\(Self.referenceName)"),
        "count": .int(3),
        "ratio": .double(Self.userTrigger),
        "enabled": .bool(true),
        "nothing": .null,
        "list": .array([.string("a"), .dictionary(["url": .string("https://example.com")])]),
        "empty": .dictionary([:]),
      ])
    ])

    let text = try ConfigurationYAML.levelText(of: tree)

    #expect(try YAMLValue.parse(text) == tree)
  }
}

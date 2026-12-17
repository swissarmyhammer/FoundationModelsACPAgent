import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Logging
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// Layered `config.yaml` loading through `ConfigurationLoader`: the builtin
/// defaults, then the user layer, then the project layer, with a key-level
/// override. An unknown top-level section gives a warning, and an unknown
/// key in a known section gives an error. Every test builds its own throwaway `user/` and
/// `workspace/.<name>/` tree under a temp directory and injects the user
/// directory and the environment, so no test touches the real home
/// directory.
@Suite struct ConfigurationLoaderTests {
  /// The dotfolder name every fixture stack is built for.
  static let agentName = "testagent"

  /// A throwaway two-layer directory tree. The OS reclaims the temp
  /// directory.
  struct Fixture {
    /// The temp root that holds every other directory.
    let root: URL
    /// The session working directory; the project layer roots under it.
    let workingDirectory: URL
    /// The injected user layer root.
    let userDirectory: URL
    /// The project layer root, `<workingDirectory>/.<name>/`.
    let projectDirectory: URL

    /// Makes the tree.
    ///
    /// - Parameter userProfiles: Whether the `profiles` folder of the user
    ///   layer gets the default profiles of the fixture marketplace
    ///   (``ProfileMarketplaceFixture``). `true` by default: the agent has
    ///   no compiled profile (D226), and a test of an other section needs a
    ///   profile whatever marketplace list a layer sets. A suite of the
    ///   profiles gives `false` and reads the fixture as a marketplace.
    init(userProfiles: Bool = true) {
      root = TestRunFolder.temporary
        .appendingPathComponent(
          "ConfigurationLoaderTests-\(UUID().uuidString)", isDirectory: true)
      workingDirectory = root.appendingPathComponent("workspace", isDirectory: true)
      userDirectory = root.appendingPathComponent("user", isDirectory: true)
      projectDirectory = workingDirectory.appendingPathComponent(
        ".\(ConfigurationLoaderTests.agentName)", isDirectory: true)
      try! FileManager.default.createDirectory(
        at: userDirectory, withIntermediateDirectories: true)
      try! FileManager.default.createDirectory(
        at: projectDirectory, withIntermediateDirectories: true)
      if userProfiles {
        try! ProfileMarketplaceFixture.copyProfiles(
          into: userDirectory.appendingPathComponent(ProfileFile.folderName, isDirectory: true))
      }
    }

    /// Writes `contents` as `config.yaml` inside `directory`.
    func writeConfig(_ contents: String, in directory: URL) {
      try! FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true)
      let fileURL = directory.appendingPathComponent(ConfigurationLoader.configFileName)
      try! contents.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// A loader over this fixture, with the user directory as the synced
    /// root of a custom home.
    ///
    /// - Parameters:
    ///   - secretStore: The store that gives the value of each secret
    ///     reference. The default is an empty in-memory store, so no load
    ///     touches the real Keychain.
    ///   - defaultProfile: The default profile of the load, which a load
    ///     uses where no layer sets `profile` or the name is unknown. The
    ///     default is the choice when no fit can be read.
    ///   - environment: The environment of the stack. Empty by default. A
    ///     suite of the profiles gives a defaults layer whose one
    ///     marketplace is the fixture marketplace.
    func makeLoader(
      secretStore: any SecretStore = InMemorySecretStore(),
      defaultProfile: DefaultProfileChoice = .profile("small"),
      environment: [String: String] = [:]
    ) throws -> ConfigurationLoader {
      try ConfigurationLoader(
        name: DotfolderName(ConfigurationLoaderTests.agentName),
        workingDirectory: workingDirectory,
        home: AgentHomeFixture.make(label: "ConfigurationLoaderTests", synced: userDirectory),
        environment: environment,
        secretStore: secretStore,
        defaultProfile: defaultProfile)
    }

    /// Writes `contents` as the project-layer `config.yaml` and loads
    /// the stack — the one-call path the codec suites decode through.
    ///
    /// - Parameters:
    ///   - contents: The project `config.yaml`.
    ///   - secretStore: The store that gives the value of each secret
    ///     reference. The default is an empty in-memory store.
    func loadProjectConfig(
      _ contents: String, secretStore: any SecretStore = InMemorySecretStore()
    ) throws -> LoadedConfiguration {
      writeConfig(contents, in: projectDirectory)
      return try makeLoader(secretStore: secretStore).load()
    }

    /// Writes `contents` as the user-layer `config.yaml` and loads the
    /// stack.
    ///
    /// - Parameters:
    ///   - contents: The user `config.yaml`.
    ///   - secretStore: The store that gives the value of each secret
    ///     reference. The default is an empty in-memory store.
    func loadUserConfig(
      _ contents: String, secretStore: any SecretStore = InMemorySecretStore()
    ) throws -> LoadedConfiguration {
      writeConfig(contents, in: userDirectory)
      return try makeLoader(secretStore: secretStore).load()
    }
  }

  /// A configuration with an unread profile of the same name in place of
  /// the profile file that the load read. The builtin configuration of a
  /// loader reads no profile file, because the agent has no compiled
  /// profile (D226). A test of an other section compares the rest of the
  /// configuration with this.
  ///
  /// - Parameter configuration: The configuration.
  /// - Returns: The configuration with an unread profile of the same name.
  static func withUnreadProfile(_ configuration: AgentConfiguration) -> AgentConfiguration {
    var comparable = configuration
    comparable.profile = ProfileConfiguration(name: configuration.profile.name)
    return comparable
  }

  // MARK: - Defaults and layering

  /// With no config file in a layer of the user or the project, the
  /// loaded configuration is the builtin configuration of the loader, but
  /// for the profile file that the load read.
  @Test func noFilesGiveTheInCodeDefaults() throws {
    let loader = try Fixture().makeLoader()

    let loaded = try loader.load()

    #expect(Self.withUnreadProfile(loaded.configuration) == loader.builtinConfiguration)
  }

  /// With no config file in a layer of the user or the project, there is
  /// no warning.
  @Test func noFilesGiveNoWarning() throws {
    #expect(try Fixture().makeLoader().load().warnings.isEmpty)
  }

  /// The builtin configuration of a loader is the in-code default with
  /// each default that the dotfolder name gives: the files tools exclude
  /// the dotfolder `.<name>/`, and no other value changes.
  @Test func theBuiltinConfigurationExcludesTheDotfolderFromTheFilesTools() throws {
    var expected = AgentConfiguration()
    expected.tools.files = .enabled(FilesToolOptions(exclude: [".\(Self.agentName)/"]))
    expected.profile = ProfileConfiguration(name: "large")

    #expect(
      try Fixture().makeLoader(defaultProfile: .profile("large"))
        .builtinConfiguration == expected)
  }

  /// The in-code default values: the theme follows the system, the keymap
  /// is the standard one, and the profile has no name and no definition: the
  /// load gives the name of the fallback profile (D226).
  @Test func inCodeDefaultsAreTheBuiltinValues() {
    let configuration = AgentConfiguration()

    #expect(configuration.theme == .system)
    #expect(configuration.keymap == .cua)
    #expect(configuration.profile.name == nil)
    #expect(configuration.profile.definition == nil)
  }

  /// A project-layer key overrides the same user-layer key. A user-layer
  /// key the project does not name survives: the merge is at key level.
  @Test func projectKeyOverridesUserKeyAtKeyLevel() throws {
    let fixture = Fixture()
    fixture.writeConfig(
      """
      theme: dark
      keymap: vim
      """, in: fixture.userDirectory)
    fixture.writeConfig(
      """
      theme: light
      """, in: fixture.projectDirectory)

    let loaded = try fixture.makeLoader().load()

    #expect(loaded.configuration.theme == .light)
    #expect(loaded.configuration.keymap == .vim)
    #expect(loaded.warnings.isEmpty)
  }

  // MARK: - The builtin default models

  /// The empty stack — no `config.yaml` in any layer — with the choice of
  /// `large` gives the profile `large` and its three model references of
  /// cli-plan.md §7 exactly. This is what a person with a Mac where `large`
  /// fits gets on a first run with no configuration, so a
  /// wrong id here stops that run.
  @Test func theEmptyStackGivesTheThreeDefaultModels() throws {
    let fixture = Fixture()

    let configured = try fixture.makeLoader(defaultProfile: .profile("large"))
      .load().configuration.profile
    let profile = try #require(configured.definition)

    #expect(configured.name == "large")
    #expect(profile.standard.map(\.stringValue) == [Self.defaultStandardModel])
    #expect(profile.flash.map(\.stringValue) == [Self.defaultFlashModel])
    #expect(profile.embedding.map(\.stringValue) == [Self.defaultEmbeddingModel])
  }

  /// The `standard` and `flash` defaults decode with MTP (multi-token
  /// prediction): each target names the MTP head of the same build as its
  /// drafter. Router loads a drafter only when the profile names it, so a
  /// default with no drafter decodes plain. The `embedding` default names
  /// no drafter.
  @Test func theStandardAndFlashDefaultsNameTheirMTPDrafter() throws {
    let fixture = Fixture()

    let profile = try #require(
      fixture.makeLoader(defaultProfile: .profile("large"))
        .load().configuration.profile.definition)

    #expect(profile.standard.map { $0.drafter?.stringValue } == [Self.defaultStandardDrafter])
    #expect(profile.flash.map { $0.drafter?.stringValue } == [Self.defaultStandardDrafter])
    #expect(profile.embedding.allSatisfy { $0.drafter == nil })
  }

  /// No default TARGET names an MTP (multi-token prediction) repository.
  /// An MTP head is a drafter and not a model: it goes in `drafter:` of a
  /// reference, and the target is the plain build. This test keeps a later
  /// edit from naming the head as the model by accident.
  ///
  /// A Hugging Face repository id keeps its case, and the marker is usually
  /// upper case. But the case is the publisher's choice, not a rule, so the
  /// match ignores case: a lower-case `mtp` names the same draft head.
  @Test(arguments: ConfigurationLoaderTests.defaultModelReferences)
  func noDefaultModelNamesAnMTPRepository(reference: FoundationModelsExtras.ModelRef) {
    #expect(!Self.namesMultiTokenPredictionRepository(reference.stringValue))
  }

  /// The MTP check reads the marker as a word of the id, wherever the word
  /// stands, and it reads no bare `mtp` inside a word.
  ///
  /// The test above runs the check over the builtin defaults, and no default
  /// holds the marker. That test thus cannot show that the check finds a
  /// marker, or that the check accepts an id it must accept. This test shows
  /// both answers, over each position the marker word can take.
  @Test(arguments: ConfigurationLoaderTests.multiTokenPredictionExamples)
  func theMTPCheckReadsTheMarkerAsAWordOfTheId(
    identifier: String, namesADraftHead: Bool
  ) {
    #expect(Self.namesMultiTokenPredictionRepository(identifier) == namesADraftHead)
  }

  /// Tells if `identifier` names a multi-token-prediction repository.
  ///
  /// One rule reads the marker: `MTP` is a word of the id. A word opens at
  /// the start of the id, after a hyphen, or after the owner separator; it
  /// closes at the end of the id or before a hyphen. The rule holds wherever
  /// the word stands — at the start of the name, in the middle, at the end,
  /// as the whole name, and in an id that has no owner separator.
  ///
  /// The rule keeps the marker a word, thus a bare `mtp` inside a word, as in
  /// `Qwen3-mtprime-4bit`, does not match, and the check accepts an id it
  /// must accept. The owner separator opens a word but does not close one,
  /// thus an owner whose whole name is `mtp` names a publisher, not a draft
  /// head.
  ///
  /// The case is the publisher's choice, not a rule, thus the match ignores
  /// case.
  ///
  /// - Parameter identifier: The model id to read.
  /// - Returns: `true` when the id names a draft head.
  private static func namesMultiTokenPredictionRepository(_ identifier: String) -> Bool {
    var searchStart = identifier.startIndex

    while let marker = identifier.range(
      of: multiTokenPredictionMarker,
      options: .caseInsensitive,
      range: searchStart..<identifier.endIndex)
    {
      if isAWord(marker, ofIdentifier: identifier) { return true }
      searchStart = identifier.index(after: marker.lowerBound)
    }

    return false
  }

  /// Tells if `range` covers a whole word of the model id `identifier`.
  ///
  /// - Parameters:
  ///   - range: The part of the id to read.
  ///   - identifier: The model id that holds `range`.
  /// - Returns: `true` when a word opener or the start of the id stands
  ///   before `range`, and a word separator or the end of the id stands
  ///   after it.
  private static func isAWord(
    _ range: Range<String.Index>, ofIdentifier identifier: String
  ) -> Bool {
    let opensAWord =
      range.lowerBound == identifier.startIndex
      || modelIdentifierWordOpeners.contains(
        identifier[identifier.index(before: range.lowerBound)])
    let closesAWord =
      range.upperBound == identifier.endIndex
      || identifier[range.upperBound] == modelIdentifierWordSeparator

    return opensAWord && closesAWord
  }

  /// Each default id has the shape `owner/name`: two parts, each one not
  /// empty, and no space in the id. This is the cheap half of the doctor's
  /// model check, and it is available now.
  @Test(arguments: ConfigurationLoaderTests.defaultModelReferences)
  func everyDefaultModelIdHasTheOwnerNameShape(reference: FoundationModelsExtras.ModelRef) {
    let identifier = reference.stringValue

    let parts = identifier.split(
      separator: Self.modelOwnerSeparator, omittingEmptySubsequences: false)
    let holdsWhitespace = identifier.contains(where: \.isWhitespace)

    #expect(parts.count == Self.modelIdentifierPartCount)
    #expect(parts.allSatisfy { !$0.isEmpty })
    #expect(!holdsWhitespace)
  }

  /// The `standard` slot default of the builtin configuration.
  private static let defaultStandardModel = "mlx-community/Qwen3.8-27B-8bit"

  /// The MTP drafter of the `standard` slot default.
  private static let defaultStandardDrafter = "mlx-community/Qwen3.8-27B-MTP-8bit"

  /// The `flash` slot default of the builtin configuration: the model of
  /// the `standard` default. Router shares one container between the two
  /// slots when they name the same model.
  private static let defaultFlashModel = "mlx-community/Qwen3.8-27B-8bit"

  /// The `embedding` slot default of the builtin configuration.
  private static let defaultEmbeddingModel = "erjigit17/embeddinggemma-300m-ane-coreml"

  /// Every model reference the builtin defaults name, over the three slots.
  private static var defaultModelReferences: [ModelRef] {
    let profile = StubProfileConfiguration.definition
    return profile.standard + profile.flash + profile.embedding
  }

  /// The word that marks a multi-token-prediction repository.
  private static let multiTokenPredictionMarker = "MTP"

  /// Model ids the MTP check reads, and the answer each one must get.
  ///
  /// The first ten hold the marker as a word, and they cover each position
  /// the word can take, in upper case and in lower case: in the middle of the
  /// name, at the end of the id, at the start of the name, as the whole name,
  /// and at the start of an id that has no owner separator. `mtprime/MTP-4bit`
  /// holds the letters twice, and only the second holding is a word, thus it
  /// shows that the check reads the id to its end.
  ///
  /// The last seven hold no marker word, and each half of the rule is
  /// necessary to keep them out. `Qwen3-mtprime-4bit` holds a bare `mtp`
  /// inside a word and `mtprime-4bit` starts with those letters, thus a rule
  /// that does not close the word admits them. `Qwen3-Xmtp-4bit` ends a word
  /// with those letters, thus a rule that does not open the word admits it.
  /// In `mtp/Qwen3-30B-4bit` and `MTP/Qwen3-30B-4bit` the whole owner is the
  /// marker. The owner separator opens a word, but it does not close one,
  /// thus these two ids name a publisher and not a draft head. A rule that
  /// closes a word at the owner separator too is symmetrical, and it admits
  /// them. That change is one character, and it makes the check reject a
  /// publisher it must accept. Both cases of the owner stand here, because
  /// the check ignores case, thus each case must get the same answer.
  /// The two builtin defaults beside them are ids the check reads every run.
  private static let multiTokenPredictionExamples: [(String, Bool)] = [
    ("mlx-community/Qwen3-30B-A3B-MTP-4bit", true),
    ("mlx-community/Qwen3-30B-A3B-mtp-4bit", true),
    ("mlx-community/Qwen3.5-9B-MTP", true),
    ("mlx-community/Qwen3.5-9B-mtp", true),
    ("mlx-community/MTP-Qwen3-30B-4bit", true),
    ("mlx-community/mtp-Qwen3-30B-4bit", true),
    ("mlx-community/MTP", true),
    ("mlx-community/mtp", true),
    ("MTP-Qwen3-4bit", true),
    ("mtprime/MTP-4bit", true),
    ("mlx-community/Qwen3-mtprime-4bit", false),
    ("mlx-community/mtprime-4bit", false),
    ("mlx-community/Qwen3-Xmtp-4bit", false),
    ("mtp/Qwen3-30B-4bit", false),
    ("MTP/Qwen3-30B-4bit", false),
    (defaultStandardModel, false),
    (defaultEmbeddingModel, false),
  ]

  /// The separator between the owner and the name of a model id.
  private static let modelOwnerSeparator: Character = "/"

  /// The separator between the words of a model name.
  private static let modelIdentifierWordSeparator: Character = "-"

  /// The characters that open a word of a model id. The owner separator opens
  /// the name, thus the first word of the name stands after it.
  private static let modelIdentifierWordOpeners: Set<Character> = [
    modelIdentifierWordSeparator, modelOwnerSeparator,
  ]

  /// The count of parts an `owner/name` model id has.
  private static let modelIdentifierPartCount = 2

  // MARK: - The theme

  /// With no file, the theme is `system`.
  @Test func theThemeDefaultsToSystem() throws {
    let loaded = try Fixture().makeLoader().load()

    #expect(loaded.configuration.theme == .system)
  }

  /// `theme` is a top-level string. It gives no unknown-section warning,
  /// and the source map names the layer that set it.
  @Test func aProjectThemeLoadsAsATopLevelString() throws {
    let loaded = try Fixture().loadProjectConfig("theme: dark\n")

    #expect(loaded.configuration.theme == .dark)
    #expect(loaded.warnings.isEmpty)
    #expect(loaded.sources["theme"] == .project)
  }

  /// A choice reads in any case, because a person sees `System`, `Light`
  /// and `Dark` in a menu.
  @Test(arguments: [("System", AgentTheme.system), ("LIGHT", .light), ("Dark", .dark)])
  func aThemeReadsInAnyCase(text: String, theme: AgentTheme) throws {
    let loaded = try Fixture().loadProjectConfig("theme: \(text)\n")

    #expect(loaded.configuration.theme == theme)
  }

  /// A value that is not a choice is an error that names each choice.
  @Test func anUnknownThemeIsAnErrorThatNamesTheChoices() throws {
    let fixture = Fixture()
    fixture.writeConfig("theme: blue\n", in: fixture.projectDirectory)

    let error = #expect(throws: (any Error).self) {
      try fixture.makeLoader().load()
    }

    let message = String(describing: error)
    #expect(message.contains("blue"))
    for theme in AgentTheme.allCases {
      #expect(message.contains(theme.rawValue))
    }
  }

  /// `theme` is one string, so a mapping body is an error.
  @Test func aThemeMappingIsAnError() throws {
    let fixture = Fixture()
    fixture.writeConfig("theme:\n  name: dark\n", in: fixture.projectDirectory)

    #expect(throws: (any Error).self) {
      try fixture.makeLoader().load()
    }
  }

  // MARK: - The keymap

  /// With no file, the keymap is `cua`.
  @Test func theKeymapDefaultsToCua() throws {
    let loaded = try Fixture().makeLoader().load()

    #expect(loaded.configuration.keymap == .cua)
  }

  /// `keymap` is a top-level string. It gives no unknown-section warning,
  /// and a choice reads in any case.
  @Test(arguments: [("vim", AgentKeymap.vim), ("Emacs", .emacs), ("CUA", .cua)])
  func aKeymapLoadsAsATopLevelString(text: String, keymap: AgentKeymap) throws {
    let loaded = try Fixture().loadProjectConfig("keymap: \(text)\n")

    #expect(loaded.configuration.keymap == keymap)
    #expect(loaded.warnings.isEmpty)
    #expect(loaded.sources["keymap"] == .project)
  }

  /// A value that is not a choice is an error that names each choice.
  @Test func anUnknownKeymapIsAnErrorThatNamesTheChoices() throws {
    let fixture = Fixture()
    fixture.writeConfig("keymap: nano\n", in: fixture.projectDirectory)

    let error = #expect(throws: (any Error).self) {
      try fixture.makeLoader().load()
    }

    let message = String(describing: error)
    #expect(message.contains("nano"))
    for keymap in AgentKeymap.allCases {
      #expect(message.contains(keymap.rawValue))
    }
  }

  // MARK: - The fonts

  /// With no file, each font role uses the default of the host.
  @Test func theFontsDefaultToNoFamilyAndNoSize() throws {
    let loaded = try Fixture().makeLoader().load()

    #expect(loaded.configuration.fonts == FontsConfiguration())
    #expect(loaded.configuration.fonts.code == FontRoleConfiguration())
  }

  /// Each role decodes its family and its size; an absent role keeps the
  /// default.
  @Test func theFontsDecodeEachRole() throws {
    let loaded = try Fixture().loadProjectConfig(
      """
      fonts:
        ui:
          family: SF Pro
          size: 13
        code:
          size: 12.5
      """)

    let fonts = loaded.configuration.fonts
    #expect(fonts.ui == FontRoleConfiguration(family: "SF Pro", size: 13))
    #expect(fonts.code == FontRoleConfiguration(size: 12.5))
    #expect(fonts.display == FontRoleConfiguration())
    #expect(loaded.warnings.isEmpty)
  }

  /// A role that is not ui, display or code is an error.
  @Test func anUnknownFontRoleIsAnError() throws {
    let fixture = Fixture()
    fixture.writeConfig("fonts:\n  title:\n    size: 20\n", in: fixture.projectDirectory)

    #expect(throws: (any Error).self) {
      try fixture.makeLoader().load()
    }
  }

  /// A key in a role that is not family or size is an error.
  @Test func anUnknownFontKeyIsAnError() throws {
    let fixture = Fixture()
    fixture.writeConfig("fonts:\n  ui:\n    weight: bold\n", in: fixture.projectDirectory)

    let error = #expect(throws: (any Error).self) {
      try fixture.makeLoader().load()
    }

    #expect(String(describing: error).contains("weight"))
  }

  /// A size that is not more than zero is an error.
  @Test func aFontSizeOfZeroIsAnError() throws {
    let fixture = Fixture()
    fixture.writeConfig("fonts:\n  code:\n    size: 0\n", in: fixture.projectDirectory)

    #expect(throws: (any Error).self) {
      try fixture.makeLoader().load()
    }
  }

  // MARK: - The per-key source map

  /// The source map names the layer that set each key, by dotted key
  /// path: the project layer wins the key both layers set, the user
  /// layer keeps the key only it set, and a key no layer set is absent,
  /// which is the builtin default (cli-plan.md §5.11).
  @Test func sourceMapNamesTheLayerThatSetEachKey() throws {
    let fixture = Fixture()
    fixture.writeConfig(
      """
      compaction:
        trigger: 0.5
        target: 0.3
      """, in: fixture.userDirectory)
    fixture.writeConfig(
      """
      compaction:
        trigger: 0.6
      """, in: fixture.projectDirectory)

    let loaded = try fixture.makeLoader().load()

    #expect(loaded.sources["compaction.trigger"] == .project)
    #expect(loaded.sources["compaction.target"] == .user)
    #expect(loaded.sources["compaction.toolOutputLimit"] == nil)
    #expect(loaded.sources["profile"] == nil)
  }

  /// Every `DotfolderStack.Source` has its own layer name, the
  /// marketplace layer included, so a report can name the layer a key
  /// came from without a fallback.
  @Test(arguments: [
    (DotfolderStack.Source.defaults, ConfigurationLayerName.defaults),
    (DotfolderStack.Source.user, ConfigurationLayerName.user),
    (DotfolderStack.Source.project, ConfigurationLayerName.project),
    (DotfolderStack.Source.marketplace, ConfigurationLayerName.marketplace),
  ])
  func eachSourceNamesItsOwnLayer(source: DotfolderStack.Source, name: ConfigurationLayerName) {
    #expect(ConfigurationLayerName(source) == name)
  }

  /// With no file in any layer the source map is empty: every key is
  /// builtin.
  @Test func noFilesGiveAnEmptySourceMap() throws {
    let fixture = Fixture()

    let loaded = try fixture.makeLoader().load()

    #expect(loaded.sources.isEmpty)
  }

  /// Two loaders with different working directories resolve different
  /// project layers, so two sessions in two repos see their own config.
  @Test func differentWorkingDirectoriesSeeDifferentProjectLayers() throws {
    let first = Fixture()
    let second = Fixture()
    first.writeConfig("theme: dark\n", in: first.projectDirectory)
    second.writeConfig("keymap: vim\n", in: second.projectDirectory)

    let firstLoaded = try first.makeLoader().load()
    let secondLoaded = try second.makeLoader().load()

    #expect(firstLoaded.configuration.theme == .dark)
    #expect(firstLoaded.configuration.keymap == .cua)
    #expect(secondLoaded.configuration.theme == .system)
    #expect(secondLoaded.configuration.keymap == .vim)
  }

  // MARK: - The user layer location

  /// The loader of the XDG home of `environment`, over `fixture`.
  ///
  /// - Parameters:
  ///   - fixture: The tree whose working directory roots the project layer.
  ///   - environment: The environment of the XDG home and of the stack.
  /// - Returns: The loader.
  /// - Throws: `DotfolderNameError`.
  private static func makeXDGLoader(
    over fixture: Fixture, environment: [String: String]
  ) throws -> ConfigurationLoader {
    let name = try DotfolderName(agentName)
    return ConfigurationLoader(
      name: name,
      workingDirectory: fixture.workingDirectory,
      home: .makeXDG(name: name, environment: environment),
      environment: environment)
  }

  /// With the XDG home, an absolute `$XDG_CONFIG_HOME` moves the user
  /// layer to `$XDG_CONFIG_HOME/<name>/`, and a file there loads.
  @Test func absoluteXDGConfigHomeIsHonored() throws {
    let fixture = Fixture()
    let xdgHome = fixture.root.appendingPathComponent("xdg", isDirectory: true)
    let xdgUserDirectory = xdgHome.appendingPathComponent(Self.agentName, isDirectory: true)
    fixture.writeConfig("theme: dark\n", in: xdgUserDirectory)
    let loader = try Self.makeXDGLoader(
      over: fixture, environment: ["XDG_CONFIG_HOME": xdgHome.path])

    let loaded = try loader.load()

    #expect(Self.userLayerPath(of: loader) == xdgUserDirectory.path)
    #expect(loaded.configuration.theme == .dark)
  }

  /// With the XDG home, a relative `$XDG_CONFIG_HOME` is invalid and
  /// ignored, and an unset one is absent: both give `~/.config/<name>/`.
  @Test(arguments: [["XDG_CONFIG_HOME": "relative/config"], [:]])
  func relativeOrUnsetXDGConfigHomeFallsBackToHomeConfig(environment: [String: String])
    throws
  {
    let fixture = Fixture()
    let loader = try Self.makeXDGLoader(over: fixture, environment: environment)
    let expected = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config", isDirectory: true)
      .appendingPathComponent(Self.agentName, isDirectory: true)

    #expect(Self.userLayerPath(of: loader) == expected.path)
  }

  /// The project layer is `<workingDirectory>/.<name>/`, with the dot.
  @Test func projectLayerIsTheDottedNameUnderTheWorkingDirectory() throws {
    let fixture = Fixture()

    let loader = try fixture.makeLoader()

    let projectLayer = loader.stack.layers.first { $0.source == .project }
    #expect(projectLayer?.root.path == fixture.projectDirectory.path)
    #expect(loader.stack.layers.map(\.source) == [.user, .project])
  }

  // MARK: - Schema errors and warnings

  /// An old layer with `recording.level` or `transcripts.location` loads
  /// (D187): each key gives a warning, and no setting moves or turns off
  /// the transcripts.
  @Test func anOldLayerWithTranscriptKeysLoadsWithAWarning() throws {
    let fixture = Fixture()

    let loaded = try fixture.loadProjectConfig(
      """
      recording:
        level: off
      transcripts:
        location: home
      """)

    #expect(
      loaded.warnings == [
        .retiredKey(section: "recording", key: "level"),
        .retiredKey(section: "transcripts", key: "location"),
      ])
    #expect(loaded.configuration == (try Fixture().makeLoader().load().configuration))
  }

  /// An old section whose body is not a mapping also loads with a warning.
  @Test func anOldScalarSectionLoadsWithAWarning() throws {
    let loaded = try Fixture().loadProjectConfig("recording: off\n")

    #expect(loaded.warnings == [.retiredSection(name: "recording")])
  }

  /// A `permissions:` section is unknown at the top level: it gives a
  /// warning, not an error, and the rest still decodes to the defaults.
  @Test func permissionsSectionGivesTheUnknownSectionWarning() throws {
    let fixture = Fixture()
    fixture.writeConfig(
      """
      permissions:
        allow:
          - "git status"
      """, in: fixture.projectDirectory)

    let loader = try fixture.makeLoader()
    let loaded = try loader.load()

    #expect(Self.withUnreadProfile(loaded.configuration) == loader.builtinConfiguration)
    #expect(loaded.warnings == [.unknownSection(name: "permissions")])
    #expect(loaded.warnings[0].description.contains("permissions"))
  }

  /// A `sandbox:` section is unknown at the top level: the shell has no
  /// sandbox (ACPA-19), so the section gives the unknown-section warning
  /// that each other unknown section gives. No special reader reads it.
  @Test func sandboxSectionGivesTheUnknownSectionWarning() throws {
    let fixture = Fixture()
    fixture.writeConfig(
      """
      sandbox:
        writePaths:
          - /tmp/cache
      """, in: fixture.projectDirectory)

    let loaded = try fixture.makeLoader().load()

    #expect(loaded.warnings == [.unknownSection(name: "sandbox")])
  }

  // MARK: - The tools that are always on

  /// One `tools:` entry that tries to turn off a tool that is always on,
  /// and the tool key that the warning names.
  struct AlwaysOnEntry: Sendable, CustomTestStringConvertible {
    /// The entry under `tools:`, with no indent on its first line.
    let entry: String

    /// The key of the tool under `tools:`.
    let tool: String

    /// The name of the case in the test report.
    var testDescription: String { entry }
  }

  /// Each entry that tries to turn off the skills tool, the `agents` tool,
  /// the `git` group or the `kanban` group. The `git` and `kanban` groups are
  /// always on (card ^zrrkt8x): a file that still turns them off loads, with
  /// the warning, and the group stays on.
  static let alwaysOnOffEntries = [
    AlwaysOnEntry(entry: "skills: false", tool: "skills"),
    AlwaysOnEntry(entry: "agents: false", tool: "agents"),
    AlwaysOnEntry(entry: "agents:\n    enabled: false", tool: "agents"),
    AlwaysOnEntry(entry: "git: false", tool: "git"),
    AlwaysOnEntry(entry: "git:\n    enabled: false", tool: "git"),
    AlwaysOnEntry(entry: "kanban: false", tool: "kanban"),
    AlwaysOnEntry(entry: "kanban:\n    enabled: false", tool: "kanban"),
  ]

  /// An entry that tries to turn off a tool that is always on loads. It
  /// gives one `cannotDisable` warning that names the tool, and the
  /// configuration is the builtin configuration.
  @Test(arguments: alwaysOnOffEntries)
  func anEntryThatTurnsOffAnAlwaysOnToolGivesTheCannotDisableWarning(
    entry: AlwaysOnEntry
  ) throws {
    let fixture = Fixture()
    fixture.writeConfig("tools:\n  \(entry.entry)\n", in: fixture.projectDirectory)
    let loader = try fixture.makeLoader()

    let loaded = try loader.load()

    #expect(loaded.warnings == [.cannotDisable(section: entry.tool)])
    #expect(loaded.warnings[0].description.contains("tools.\(entry.tool)"))
    #expect(Self.withUnreadProfile(loaded.configuration) == loader.builtinConfiguration)
  }

  /// An entry that keeps an always-on tool on, and an empty marketplace
  /// list, give no warning.
  @Test(arguments: [
    "skills: true", "marketplaces: []", "agents: true",
    "agents:\n    enabled: true", "git: true", "git:\n    enabled: true", "kanban: true",
    "kanban:\n    enabled: true",
  ])
  func anEntryThatKeepsAnAlwaysOnToolOnGivesNoWarning(entry: String) throws {
    let fixture = Fixture()

    let loaded = try fixture.loadProjectConfig("tools:\n  \(entry)\n")

    #expect(loaded.warnings.isEmpty)
  }

  /// A `cannotDisable` warning writes one `warning` record, with the
  /// dotted tool section in its metadata.
  @Test func theCannotDisableWarningWritesOneWarningWithTheToolSectionInMetadata() async throws {
    let fixture = Fixture()
    fixture.writeConfig("tools:\n  skills: false\n", in: fixture.projectDirectory)

    let records = try await TelemetryCapture.run(forbidding: []) { context in
      _ = try fixture.makeLoader().load()
      return context.logRecords
    }

    let sectionKey = ACPAgentTelemetry.LogMetadataKey.configSection
    let sectionRecords = records.filter { $0.metadata[sectionKey] != nil }
    #expect(sectionRecords.count == 1)
    let record = try #require(sectionRecords.first)
    #expect(record.level == .warning)
    #expect(record.metadata[sectionKey] == .string("tools.skills"))
  }

  // MARK: - The warning log record

  /// The label of each logger of the configuration loader.
  private static let configurationLoggerLabel = "FoundationModelsACPAgent.Configuration"

  /// The value inside the unknown section of the log case. A configuration
  /// value can be a secret, so no record may hold it.
  private static let unknownSectionValue = "configuration-loader-unknown-section-value"

  /// An unknown section writes one `warning` record. The section name is in
  /// the metadata of the record, and no record holds the value in the
  /// section.
  @Test func anUnknownSectionWritesOneWarningWithTheSectionNameInMetadata() async throws {
    let fixture = Fixture()
    fixture.writeConfig(
      """
      permissions:
        allow:
          - "\(Self.unknownSectionValue)"
      """, in: fixture.projectDirectory)

    let records = try await TelemetryCapture.run(forbidding: [Self.unknownSectionValue]) {
      context in
      _ = try fixture.makeLoader().load()
      return context.logRecords
    }

    let sectionKey = ACPAgentTelemetry.LogMetadataKey.configSection
    let sectionRecords = records.filter { $0.metadata[sectionKey] != nil }
    #expect(sectionRecords.count == 1)
    let record = try #require(sectionRecords.first)
    #expect(record.level == .warning)
    #expect(record.metadata[sectionKey] == .string("permissions"))
  }

  /// The logger of the configuration loader has the module label and the
  /// category of the configuration.
  @Test func configurationLoggerHasTheModuleLabel() {
    #expect(ACPAgentTelemetry.logger(.configuration).label == Self.configurationLoggerLabel)
  }

  /// An unknown key inside a known section is an error that names the
  /// section and the key.
  @Test func unknownKeyInsideKnownSectionIsAnError() throws {
    let fixture = Fixture()
    fixture.writeConfig("compaction:\n  triger: 0.5\n", in: fixture.userDirectory)

    #expect(throws: ConfigurationError.unknownKey(section: "compaction", key: "triger")) {
      try fixture.makeLoader().load()
    }
  }

  /// A document whose root is not a mapping cannot hold sections.
  @Test func nonMappingDocumentIsAnError() throws {
    let fixture = Fixture()
    fixture.writeConfig("- just\n- a\n- list\n", in: fixture.projectDirectory)

    #expect(throws: ConfigurationError.documentNotAMapping) {
      try fixture.makeLoader().load()
    }
  }

  /// The `tools` section decodes its body through the codec: a
  /// `shell: false` disables the tool.
  @Test func toolsBodyDecodesThroughTheCodec() throws {
    let fixture = Fixture()

    let loaded = try fixture.loadProjectConfig(
      """
      tools:
        shell: false
      """)

    #expect(loaded.configuration.tools.shell == .disabled)
    #expect(loaded.warnings.isEmpty)
  }

  // MARK: - Section values

  /// The `profile` and `compaction` sections decode, and a key that is not
  /// set keeps its default.
  @Test func profileAndCompactionSectionsDecode() throws {
    let fixture = Fixture()
    fixture.writeConfig(
      """
      profile: small
      compaction:
        trigger: \(Self.configuredTrigger)
        toolOutputLimit: \(Self.configuredToolOutputLimit)
      """, in: fixture.projectDirectory)

    let loaded = try fixture.makeLoader().load()
    let defaults = AgentConfiguration()

    #expect(loaded.configuration.profile.name == "small")
    #expect(loaded.configuration.profile.definition?.name == "small")
    #expect(loaded.configuration.compaction.trigger == Self.configuredTrigger)
    #expect(loaded.configuration.compaction.target == defaults.compaction.target)
    #expect(loaded.configuration.compaction.toolOutputLimit == Self.configuredToolOutputLimit)
    #expect(loaded.configuration.compaction.hardCeiling == nil)
  }

  /// The `repetition` section decodes its keys into Router's
  /// `RepetitionDetection`, and a key that is not set keeps Router's
  /// default.
  @Test func theRepetitionSectionDecodesAndKeepsRouterDefaults() throws {
    let fixture = Fixture()

    let loaded = try fixture.loadProjectConfig(
      """
      repetition:
        isEnabled: false
        windowTokens: \(Self.configuredWindowTokens)
      """)

    let detection = loaded.configuration.repetition.detection
    #expect(!detection.isEnabled)
    #expect(detection.windowTokens == Self.configuredWindowTokens)
    #expect(detection.minimumLineLength == RepetitionDetection.defaultMinimumLineLength)
    #expect(detection.recoveriesPerAnswer == RepetitionDetection.defaultRecoveriesPerAnswer)
    #expect(detection.passTokenLimit == RepetitionDetection.defaultPassTokenLimit)
  }

  /// The line-shape and reasoning keys of the `repetition` section decode
  /// into Router's `RepetitionDetection` (task ^7fsfw7y).
  @Test func theLineShapeAndReasoningKeysDecodeIntoTheDetection() throws {
    let loaded = try Fixture().loadProjectConfig(
      """
      repetition:
        comparesLineShapes: false
        shortLineRepeatThreshold: \(Self.configuredShortLineRepeatThreshold)
        reasoningTokenLimit: \(Self.configuredReasoningTokenLimit)
      """)

    let detection = loaded.configuration.repetition.detection
    #expect(!detection.comparesLineShapes)
    #expect(detection.shortLineRepeatThreshold == Self.configuredShortLineRepeatThreshold)
    #expect(detection.reasoningTokenLimit == Self.configuredReasoningTokenLimit)
  }

  /// A `repetition` section without the line-shape and reasoning keys keeps
  /// Router's default for each of them. An absent `reasoningTokenLimit` is
  /// Router's limit, not "no limit".
  @Test func absentLineShapeAndReasoningKeysKeepRouterDefaults() throws {
    let loaded = try Fixture().loadProjectConfig(
      """
      repetition:
        windowTokens: \(Self.configuredWindowTokens)
      """)

    let detection = loaded.configuration.repetition.detection
    #expect(detection.comparesLineShapes == RepetitionDetection.defaultComparesLineShapes)
    #expect(
      detection.shortLineRepeatThreshold == RepetitionDetection.defaultShortLineRepeatThreshold)
    #expect(detection.reasoningTokenLimit == RepetitionDetection.defaultReasoningTokenLimit)
  }

  /// `repetition.reasoningTokenLimit: null` gives a detection with no
  /// reasoning token limit.
  @Test func aNullReasoningTokenLimitGivesNoLimit() throws {
    let loaded = try Fixture().loadProjectConfig(
      """
      repetition:
        reasoningTokenLimit: null
      """)

    #expect(loaded.configuration.repetition.detection.reasoningTokenLimit == nil)
  }

  /// `repetition.identicalToolCallLimit` decodes into Router's
  /// `RepetitionDetection` (Router task ^8eq31j0).
  @Test func theIdenticalToolCallLimitDecodesIntoTheDetection() throws {
    let loaded = try Fixture().loadProjectConfig(
      """
      repetition:
        identicalToolCallLimit: \(Self.configuredIdenticalToolCallLimit)
      """)

    #expect(
      loaded.configuration.repetition.detection.identicalToolCallLimit
        == Self.configuredIdenticalToolCallLimit)
  }

  /// An absent `identicalToolCallLimit` keeps Router's default limit, and a
  /// `null` gives no limit.
  @Test func anAbsentIdenticalToolCallLimitKeepsTheDefaultAndNullGivesNoLimit() throws {
    let absent = try Fixture().loadProjectConfig(
      """
      repetition:
        windowTokens: \(Self.configuredWindowTokens)
      """)
    let null = try Fixture().loadProjectConfig(
      """
      repetition:
        identicalToolCallLimit: null
      """)

    #expect(
      absent.configuration.repetition.detection.identicalToolCallLimit
        == RepetitionDetection.defaultIdenticalToolCallLimit)
    #expect(null.configuration.repetition.detection.identicalToolCallLimit == nil)
  }

  /// With no `repetition` section, the detection is Router's default one.
  @Test func anAbsentRepetitionSectionGivesRouterDefaultDetection() throws {
    let loaded = try Fixture().makeLoader().load()

    #expect(loaded.configuration.repetition.detection == RepetitionDetection())
  }

  /// A key in the `repetition` section that Router does not name is an
  /// error, as in each other checked section.
  @Test func anUnknownRepetitionKeyIsAnError() throws {
    let fixture = Fixture()
    fixture.writeConfig("repetition:\n  windowSize: 10\n", in: fixture.projectDirectory)

    #expect(throws: ConfigurationError.unknownKey(section: "repetition", key: "windowSize")) {
      try fixture.makeLoader().load()
    }
  }

  /// `profile: <name>` selects the profile file of that name, and the slot
  /// models come from it.
  @Test func theNameSelectsTheModelsOfTheProfile() throws {
    let fixture = Fixture()

    let loaded = try fixture.loadProjectConfig("profile: small\n")

    let small = try ProfileMarketplaceFixture.profile(named: "small")
    #expect(loaded.configuration.profile.definition?.name == "small")
    #expect(loaded.configuration.profile.definition?.standard == small.standard)
    #expect(loaded.warnings.isEmpty)
  }

  /// A profile file of the project layer is selected by its name.
  @Test func theNameSelectsAProjectProfileFile() throws {
    let fixture = Fixture()
    try writeProfileFile(
      named: "custom", contents: "standard:\n  - \(Self.configuredStandardModel)\n",
      in: fixture.projectDirectory)

    let loaded = try fixture.loadProjectConfig("profile: custom\n")

    #expect(loaded.configuration.profile.definition?.standard == [ModelRef(Self.configuredStandardModel)])
  }

  /// A selected profile file that does not decode is a load error.
  @Test func aBadSelectedProfileFileIsAnError() throws {
    let fixture = Fixture()
    try writeProfileFile(named: "custom", contents: "slots: []\n", in: fixture.projectDirectory)

    #expect(throws: ProfileFileError.self) { try fixture.loadProjectConfig("profile: custom\n") }
  }

  /// A `profile` name that no layer has.
  static let unknownProfileName = "nosuch"

  /// Loads the stack with ``unknownProfileName`` as the `profile` of the
  /// user level.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The loaded configuration.
  /// - Throws: What the load throws.
  static func loadUnknownUserProfile(in fixture: Fixture) throws -> LoadedConfiguration {
    fixture.writeConfig("profile: \(unknownProfileName)\n", in: fixture.userDirectory)
    return try fixture.makeLoader().load()
  }

  /// A user-level name that no layer has gives one warning that names the
  /// value, each available name and the fallback.
  @Test func anUnknownUserNameGivesOneWarning() throws {
    let loaded = try Self.loadUnknownUserProfile(in: Fixture())

    #expect(
      loaded.warnings == [
        .unknownProfile(
          name: Self.unknownProfileName, available: ProfileMarketplaceFixture.profileNames,
          fallback: "small")
      ])
  }

  /// The message of the warning names the value and each available name.
  @Test func theUnknownNameWarningNamesTheValueAndTheProfiles() throws {
    let loaded = try Self.loadUnknownUserProfile(in: Fixture())

    let message = try #require(loaded.warnings.first).description
    #expect(([Self.unknownProfileName] + ProfileMarketplaceFixture.profileNames).allSatisfy(message.contains))
  }

  /// A user-level name that no layer has loads the fallback profile.
  @Test func anUnknownUserNameUsesTheFallbackProfile() throws {
    let loaded = try Self.loadUnknownUserProfile(in: Fixture())

    #expect(loaded.configuration.profile.definition?.name == "small")
  }

  /// Loads the stack with an empty marketplace list at the project level:
  /// no layer has a profile, because the agent has no compiled profile
  /// (D226).
  ///
  /// - Returns: The loaded configuration.
  /// - Throws: What the load throws.
  static func loadWithNoMarketplace() throws -> LoadedConfiguration {
    try Fixture(userProfiles: false).loadProjectConfig("tools:\n  marketplaces: []\n")
  }

  /// A load where no layer has a profile gives one warning that names the
  /// fallback profile.
  @Test func aLoadWithNoProfileGivesTheNoProfileWarning() throws {
    let fixture = Fixture(userProfiles: false)
    let loaded = try fixture.loadProjectConfig("tools:\n  marketplaces: []\n")

    let userFile = Self.configPath(in: fixture.userDirectory)
    #expect(
      loaded.warnings == [
        .noProfile(
          name: "small", fallback: "small",
          choices: ProfileChoices(
            defaultMarketplace: ToolsConfiguration.defaultMarketplaceURL, defaults: .notListed,
            found: [],
            marketplacesFile: ProfileChoices.File(
              path: Self.configPath(in: fixture.projectDirectory), setsKey: true,
              overridden: userFile),
            profileFile: ProfileChoices.File(path: userFile, setsKey: false)))
      ])
  }

  /// The path of the `config.yaml` of a layer folder, as a message names it.
  ///
  /// - Parameter directory: The folder of the layer.
  /// - Returns: The path.
  static func configPath(in directory: URL) -> String {
    directory.appendingPathComponent(ConfigurationLoader.configFileName, isDirectory: false).path
  }

  /// A load where no layer has a profile gives a profile that is not
  /// available.
  @Test func aLoadWithNoProfileGivesAnUnavailableProfile() throws {
    #expect(try Self.loadWithNoMarketplace().configuration.profile.isUnavailable)
  }

  /// A load where a layer has the profile gives an available profile.
  @Test func aLoadWithTheProfileGivesAnAvailableProfile() throws {
    #expect(try !Fixture().makeLoader().load().configuration.profile.isUnavailable)
  }

  /// The merged marketplace list of the stack is the list of the layers.
  @Test func theMarketplaceSourcesAreTheMergedList() throws {
    let loader = try Fixture().makeLoader(
      environment: ProfileMarketplaceFixture.makeDefaultsEnvironment(name: Self.agentName))

    #expect(try loader.marketplaceSources() == [ProfileMarketplaceFixture.source])
  }

  /// A load reads the profiles of the marketplace layer of its own list.
  @Test func aLoadReadsTheProfilesOfTheMarketplaceLayer() throws {
    let loader = try Fixture(userProfiles: false).makeLoader(
      environment: ProfileMarketplaceFixture.makeDefaultsEnvironment(name: Self.agentName))

    #expect(try loader.load().configuration.profile.definition?.standard
      == ProfileMarketplaceFixture.profile(named: "small").standard)
  }

  /// The check of a write refuses a name that no layer has, and the error
  /// lists every available name.
  @Test func theCheckOfAWriteRefusesAnUnknownName() throws {
    let loader = try Fixture().makeLoader()

    #expect(
      throws: ProfileStoreError.unknownProfile(
        name: Self.unknownProfileName, available: ProfileMarketplaceFixture.profileNames)
    ) {
      try loader.check(
        dotfolderRoot: .dictionary(["profile": .string(Self.unknownProfileName)]),
        requiresKnownProfile: true)
    }
  }

  /// The check of a write that does not select the profile accepts a name
  /// that no layer has, as the load does.
  @Test func theCheckOfAnOtherWriteAcceptsAnUnknownName() throws {
    let loader = try Fixture().makeLoader()

    try loader.check(
      dotfolderRoot: .dictionary(["profile": .string(Self.unknownProfileName)]),
      requiresKnownProfile: false)
  }

  /// The old map form loads: `preset` gives the name, with no warning.
  @Test func theOldPresetGivesTheName() throws {
    let fixture = Fixture()

    let loaded = try fixture.loadProjectConfig("profile:\n  preset: small\n")

    #expect(loaded.configuration.profile.name == "small")
    #expect(loaded.warnings.isEmpty)
  }

  /// Each other key of the old map form gives a warning, and the agent
  /// ignores it.
  @Test func theOtherKeysOfTheOldMapFormGiveWarnings() throws {
    let fixture = Fixture()

    let loaded = try fixture.loadProjectConfig(
      """
      profile:
        name: pair
        description: a label
        standard:
          - \(Self.configuredStandardModel)
        decisionContext: 4096
        kvBits: 8
      """)

    #expect(
      loaded.warnings == [
        .retiredKey(section: "profile", key: "decisionContext"),
        .retiredKey(section: "profile", key: "description"),
        .retiredKey(section: "profile", key: "kvBits"),
        .retiredKey(section: "profile", key: "name"),
        .retiredKey(section: "profile", key: "standard"),
      ])
    #expect(loaded.configuration.profile.name == "small")
  }

  /// An unknown key of the old map form is an error.
  @Test func anUnknownKeyOfTheOldMapFormIsAnError() throws {
    let fixture = Fixture()

    #expect(throws: ConfigurationError.unknownKey(section: "profile", key: "slots")) {
      try fixture.loadProjectConfig("profile:\n  slots: []\n")
    }
  }

  /// The empty stack gives Router's decision candidates: the config
  /// names no decision model of its own.
  @Test func theEmptyStackGivesRouterDecisionCandidates() throws {
    let fixture = Fixture()

    let profile = try #require(fixture.makeLoader().load().configuration.profile.definition)

    #expect(profile.decision == ProfileDefinition.defaultDecisionCandidates)
  }

  /// The empty stack gives Router's decision context.
  @Test func theEmptyStackGivesRouterDecisionContext() throws {
    let fixture = Fixture()

    let profile = try #require(fixture.makeLoader().load().configuration.profile.definition)

    #expect(profile.decisionContext == ProfileDefinition.defaultDecisionContext)
  }

  /// The `compaction.trigger` the section test writes; it differs from the
  /// default so the decode is observable.
  private static let configuredTrigger = 0.7

  /// The `compaction.toolOutputLimit` the section test writes.
  private static let configuredToolOutputLimit = 4000

  /// The `repetition.windowTokens` the section test writes. It differs
  /// from Router's default, thus the decode is observable.
  private static let configuredWindowTokens = 512

  /// The `repetition.shortLineRepeatThreshold` the line-shape test writes.
  /// It differs from Router's default, thus the decode is observable.
  private static let configuredShortLineRepeatThreshold = 3

  /// The `repetition.reasoningTokenLimit` the line-shape test writes. It
  /// differs from Router's default, thus the decode is observable.
  private static let configuredReasoningTokenLimit = 4096

  /// The `repetition.identicalToolCallLimit` the tool-call test writes. It
  /// differs from Router's default, thus the decode is observable.
  private static let configuredIdenticalToolCallLimit = 5

  /// The `profile.standard` model that the test of an old layer writes.
  private static let configuredStandardModel = "org/standard-override"

  // MARK: - Helpers

  /// The path of `loader`'s user layer root.
  private static func userLayerPath(of loader: ConfigurationLoader) -> String? {
    loader.stack.layers.first { $0.source == .user }?.root.path
  }
}

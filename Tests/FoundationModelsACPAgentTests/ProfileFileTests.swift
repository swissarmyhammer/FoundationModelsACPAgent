import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The profile files: the three default profiles of the fixture
/// marketplace, `large`, `medium` and `small` (the same files as the skills
/// marketplace), the decode of one profile file, and its `requires` key. A
/// file must name its `standard` models: the router has no default standard
/// model. An other key that a file leaves out takes the default of Router's
/// `ProfileDefinition`, and not a key of an other profile.
@Suite struct ProfileFileTests {
  /// The path that each decode in this suite names in its errors.
  private static let path = "/tmp/profiles/custom.yaml"

  /// The name of the profile of ``path``.
  private static let name = "custom"

  /// The `standard` model of each decode in this suite that tests an other
  /// key.
  private static let standardModel: ModelRef = "mlx-community/Qwen3-4B-4bit"

  /// The `standard` key of each decode in this suite that tests an other
  /// key: a profile file must name its `standard` models.
  private static let standardLine = "standard:\n  - \(standardModel.repo)\n"

  /// The embedding model of each default profile.
  private static let embedding: [ModelRef] = ["erjigit17/embeddinggemma-300m-ane-coreml"]

  /// The JSON encoding of a profile, with sorted keys, because
  /// `ProfileDefinition` is not `Equatable`.
  ///
  /// - Parameter profile: The profile.
  /// - Returns: The JSON text.
  /// - Throws: The encoding error.
  static func encoding(of profile: ProfileDefinition) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return String(decoding: try encoder.encode(profile), as: UTF8.self)
  }

  /// A profile with one model in the `standard` and `flash` slots, and the
  /// embedding and the decision of the default profiles.
  ///
  /// - Parameters:
  ///   - name: The name.
  ///   - description: The description.
  ///   - model: The model of the `standard` and `flash` slots.
  ///   - kvCache: The KV cache quantization, or `nil` for fp16.
  /// - Returns: The profile.
  private static func profile(
    name: String, description: String, model: ModelRef, kvCache: KVCacheQuantization? = nil
  ) -> ProfileDefinition {
    ProfileDefinition(
      name: name, description: description, standard: [model], flash: [model],
      embedding: embedding, kvCacheQuantization: kvCache)
  }

  /// Decodes the text of a profile file at ``path``.
  ///
  /// - Parameter text: The text of the file.
  /// - Returns: The profile.
  /// - Throws: ``ProfileFileError``.
  private static func decode(_ text: String) throws -> ProfileDefinition {
    try ProfileFile.definition(ofText: text, name: name, path: path)
  }

  // MARK: - The default profiles of the fixture marketplace

  /// Each file of the fixture marketplace decodes, under its name.
  @Test func eachFixtureProfileDecodes() throws {
    #expect(try ProfileMarketplaceFixture.profiles().map(\.name) == ProfileMarketplaceFixture.profileNames)
  }

  /// `large` is Qwen3.8 27B at 8 bits with its 8-bit MTP drafter and an
  /// 8-bit KV cache. The 8-bit KV cache gives a larger window than a
  /// 16-bit cache in the same memory (task ^wx4ewrs).
  @Test func largeIsTheEightBitModelWithItsDrafterAndAnEightBitKVCache() throws {
    let expected = Self.profile(
      name: "large",
      description: "Qwen3.8 27B 8-bit with its MTP drafter.",
      model: ModelRef(
        repo: "mlx-community/Qwen3.8-27B-8bit", drafter: "mlx-community/Qwen3.8-27B-MTP-8bit"),
      kvCache: .bits8)

    let large = try ProfileMarketplaceFixture.profile(named: "large")

    #expect(try Self.encoding(of: large) == Self.encoding(of: expected))
  }

  /// `medium` is Qwen3.8 27B at 4 bits with its 4-bit MTP drafter and an
  /// 8-bit KV cache. The 8-bit KV cache gives a larger window than a
  /// 16-bit cache in the same memory (task ^wx4ewrs).
  @Test func mediumIsTheFourBitModelWithItsDrafterAndAnEightBitKVCache() throws {
    let expected = Self.profile(
      name: "medium",
      description: "Qwen3.8 27B 4-bit with its MTP drafter.",
      model: ModelRef(
        repo: "mlx-community/Qwen3.8-27B-4bit", drafter: "mlx-community/Qwen3.8-27B-MTP-4bit"),
      kvCache: .bits8)

    let medium = try ProfileMarketplaceFixture.profile(named: "medium")

    #expect(try Self.encoding(of: medium) == Self.encoding(of: expected))
  }

  /// `small` is Qwen3.5 9B at 4 bits with its 4-bit MTP drafter and an
  /// 8-bit KV cache.
  @Test func smallIsTheNineBModelWithItsDrafterAndAnEightBitKVCache() throws {
    let expected = Self.profile(
      name: "small",
      description: "Qwen3.5 9B 4-bit with its MTP drafter and an 8-bit KV cache.",
      model: ModelRef(
        repo: "mlx-community/Qwen3.5-9B-4bit", drafter: "mlx-community/Qwen3.5-9B-MTP-4bit"),
      kvCache: .bits8)

    let small = try ProfileMarketplaceFixture.profile(named: "small")

    #expect(try Self.encoding(of: small) == Self.encoding(of: expected))
  }

  /// The models of the default profile `small` of the skills marketplace, as its file writes
  /// them: the `decision` list is the `standard` list, entry for entry.
  private static let smallOfTheSkillsMarketplace = """
    standard:
      - repo: mlx-community/Qwen3.5-9B-4bit
        drafter: mlx-community/Qwen3.5-9B-MTP-4bit
    decision:
      - repo: mlx-community/Qwen3.5-9B-4bit
        drafter: mlx-community/Qwen3.5-9B-MTP-4bit
    kvBits: 8
    requires: "0.1.0"
    """

  /// A profile whose `decision` list names its standard model decodes to one model for both
  /// slots, drafter included: Router then loads that model once, and no separate decision model.
  @Test func aProfileThatDecidesOnItsStandardModelNamesOneModel() throws {
    let small = try Self.decode(Self.smallOfTheSkillsMarketplace)

    #expect(
      small.standard == [
        ModelRef(repo: "mlx-community/Qwen3.5-9B-4bit", drafter: "mlx-community/Qwen3.5-9B-MTP-4bit")
      ])
    #expect(small.decision == small.standard)
  }

  // MARK: - The decode of a file

  /// An empty file names no standard model: it is an error, and never a
  /// default model, because the router has no default standard model.
  @Test func anEmptyFileIsAnErrorThatNamesNoStandardModel() {
    #expect(throws: ProfileFileError.noStandardModel(path: Self.path)) {
      try Self.decode("")
    }
  }

  /// A file with no `standard` key is an error, also when it names other
  /// keys.
  @Test func aFileWithNoStandardKeyIsAnError() {
    #expect(throws: ProfileFileError.noStandardModel(path: Self.path)) {
      try Self.decode("kvBits: 8\n")
    }
  }

  /// The error of a file with no `standard` key names the file and tells
  /// the user to add the key.
  @Test func theErrorOfAFileWithNoStandardKeyTellsTheUserToAddIt() {
    #expect(
      ProfileFileError.noStandardModel(path: Self.path).description
        == "the profile file \(Self.path) names no standard model: add a \"standard\" list of "
        + "models to it, because the agent has no default standard model")
  }

  /// A file that names only `standard` gets the default of Router for each
  /// other key, and not a key of `large.yaml`. The `flash` default is the
  /// `standard` list of the file.
  @Test func aFileWithOnlyStandardGetsTheDefaultsOfRouterForEachOtherKey() throws {
    let expected = ProfileDefinition(name: Self.name, standard: [Self.standardModel])

    let decoded = try Self.decode(Self.standardLine)

    #expect(try Self.encoding(of: decoded) == Self.encoding(of: expected))
  }

  /// `kvBits: 8` gives an 8-bit KV cache.
  @Test func eightKVBitsGiveAnEightBitKVCache() throws {
    #expect(try Self.decode(Self.standardLine + "kvBits: 8\n").kvCacheQuantization == .bits8)
  }

  /// `kvBits: 4` gives a 4-bit KV cache.
  @Test func fourKVBitsGiveAFourBitKVCache() throws {
    #expect(try Self.decode(Self.standardLine + "kvBits: 4\n").kvCacheQuantization == .bits4)
  }

  /// `cluster: off` keeps the models of the profile on this Mac
  /// (task ^j1vfmkf).
  @Test func clusterOffKeepsTheModelsOnThisMac() throws {
    #expect(try Self.decode(Self.standardLine + "cluster: off\n").cluster == .off)
  }

  /// No `cluster` follows the cluster mode of the router.
  @Test func noClusterFollowsTheRouter() throws {
    #expect(try Self.decode(Self.standardLine).cluster == nil)
  }

  /// No `kvBits` gives an unquantized KV cache, also when the default
  /// `large` has `kvBits: 8`.
  @Test func noKVBitsGiveAnUnquantizedKVCache() throws {
    #expect(try Self.decode(Self.standardLine).kvCacheQuantization == nil)
  }

  /// A `kvBits` other than 8 or 4 is an error that names the file.
  @Test func sixKVBitsAreAnErrorThatNamesTheFile() {
    do {
      _ = try Self.decode(Self.standardLine + "kvBits: 6\n")
      Issue.record("expected a ProfileFileError")
    } catch {
      #expect(String(describing: error).contains(Self.path))
    }
  }

  /// A key that a profile does not have is an error that names the file and
  /// the key.
  @Test func anUnknownKeyIsAnError() {
    #expect(throws: ProfileFileError.unknownKey(path: Self.path, key: "slots")) {
      try Self.decode("slots: []\n")
    }
  }

  /// A `name` key that is not the name of the file is an error.
  @Test func aNameThatIsNotTheFileNameIsAnError() {
    #expect(throws: ProfileFileError.nameMismatch(path: Self.path, name: "other")) {
      try Self.decode("name: other\n")
    }
  }

  /// A `name` key that is the name of the file is valid.
  @Test func aNameThatIsTheFileNameIsValid() throws {
    #expect(try Self.decode(Self.standardLine + "name: custom\n").name == Self.name)
  }

  /// A value of the wrong type is an error that names the file.
  @Test func aBadValueIsAnErrorThatNamesTheFile() {
    do {
      _ = try Self.decode("standard: 5\n")
      Issue.record("expected a ProfileFileError")
    } catch {
      #expect(String(describing: error).contains(Self.path))
    }
  }

  /// A file whose text is not a mapping is an error.
  @Test func aFileThatIsNotAMappingIsAnError() {
    #expect(throws: ProfileFileError.notAMapping(path: Self.path)) {
      try Self.decode("- large\n")
    }
  }

  /// The text of a profile with an fp16 KV cache decodes back to the same
  /// profile: no `kvBits` key in the text gives fp16 again.
  @Test func theTextOfAnFP16ProfileDecodesBack() throws {
    let expected = Self.profile(
      name: Self.name, description: "fp16", model: Self.standardModel)

    let decoded = try Self.decode(ProfileFile.text(of: expected))

    #expect(try Self.encoding(of: decoded) == Self.encoding(of: expected))
  }

  /// The text of a profile with an 8-bit KV cache decodes back to the same
  /// profile.
  @Test func theTextOfAProfileDecodesBack() throws {
    let small = try ProfileMarketplaceFixture.profile(named: "small")
    var expected = small
    expected.name = Self.name

    let decoded = try Self.decode(ProfileFile.text(of: small))

    #expect(try Self.encoding(of: decoded) == Self.encoding(of: expected))
  }

  // MARK: - The requires key

  /// Decodes the text of a profile file at ``path`` with its `requires`
  /// key.
  ///
  /// - Parameter text: The text of the file.
  /// - Returns: The profile and its `requires` value.
  /// - Throws: ``ProfileFileError``.
  private static func contents(_ text: String) throws -> ProfileFileContents {
    try ProfileFile.contents(ofText: text, name: name, path: path)
  }

  /// A quoted `requires` gives the version.
  @Test func aQuotedRequiresGivesTheVersion() throws {
    #expect(
      try Self.contents(Self.standardLine + "requires: \"0.2.0\"\n").requires
        == AgentVersion(parsing: "0.2.0"))
  }

  /// A file with no `requires` has no version.
  @Test func noRequiresGivesNoVersion() throws {
    #expect(try Self.contents(Self.standardLine).requires == nil)
  }

  /// The `requires` key is not a key of Router's profile: the profile of a
  /// file with only `standard` and `requires` is the profile of `standard`
  /// alone.
  @Test func requiresIsNotAKeyOfTheProfile() throws {
    let expected = ProfileDefinition(name: Self.name, standard: [Self.standardModel])

    let decoded = try Self.decode(Self.standardLine + "requires: \"0.1.0\"\n")

    #expect(try Self.encoding(of: decoded) == Self.encoding(of: expected))
  }

  /// A bare number that YAML reads as a fraction is an error that names
  /// the file: the version must be quoted.
  @Test func anUnquotedFractionRequiresIsAnErrorThatNamesTheFile() {
    do {
      _ = try Self.contents("requires: 0.1\n")
      Issue.record("expected a ProfileFileError")
    } catch {
      #expect(String(describing: error).contains(Self.path))
    }
  }

  /// A `requires` that is not a version is an error that names the file.
  @Test func aRequiresThatIsNotAVersionIsAnErrorThatNamesTheFile() {
    do {
      _ = try Self.contents("requires: \"soon\"\n")
      Issue.record("expected a ProfileFileError")
    } catch {
      #expect(String(describing: error).contains(Self.path))
    }
  }

  /// Each default profile of the fixture marketplace has a `requires` that
  /// this agent meets.
  @Test func eachFixtureProfileRequiresAVersionThatThisAgentMeets() throws {
    for name in ProfileMarketplaceFixture.profileNames {
      let file = ProfileMarketplaceFixture.folder
        .appendingPathComponent(ProfileFile.folderName, isDirectory: true)
        .appendingPathComponent("\(name).\(ProfileFile.fileExtension)", isDirectory: false)
      let requires = try #require(
        try ProfileFile.contents(
          ofText: String(contentsOf: file, encoding: .utf8), name: name, path: file.path
        ).requires)
      #expect(requires <= AgentVersion.current)
    }
  }
}

import Foundation
import FoundationModelsACPAgent
import FoundationModelsExtras
import FoundationModelsRouter
import FoundationModelsSkills

/// The fixture marketplace of the model profiles (D226): a local folder,
/// read as a `file://` marketplace, whose `profiles` folder holds
/// `large.yaml`, `medium.yaml` and `small.yaml`.
///
/// The agent has no compiled profile. The default profiles are in the
/// `profiles` folder of the skills marketplace, and a test must not use the
/// network. Thus a test that needs the default profiles names this folder
/// in its `tools.marketplaces` list. The models are those of the files of
/// the skills repository (commit f172499), with their `requires` key. The
/// `MARKETPLACE.md` states the default profiles in its `defaultProfiles`
/// list, as the skills repository does.
///
/// The folder name has no `.git` suffix, thus the marketplace store reads
/// the folder directly: there is no fetch, no clone and no cache.
///
/// The source has no `path`, thus the folder has the layout of a
/// marketplace repository that FoundationModelsMarketplaces reads: the layer
/// root is the `skills` folder (absent here, so the fixture gives no skill),
/// and the `profiles` folder and the `MARKETPLACE.md` document are at the root
/// of the folder (`MarketplaceLayer.marketplaceRoot`).
public enum ProfileMarketplaceFixture {
  /// The name of the folder in the resources of the test support.
  static let folderName = "ProfileMarketplace"

  /// The `description` of the front matter of the `MARKETPLACE.md` of the
  /// fixture.
  public static let marketplaceDescription =
    "The fixture marketplace of the default model profiles of the tests."

  /// The scheme of a local folder marketplace.
  static let fileScheme = "file://"

  /// The names of the profiles of the fixture, from the largest to the
  /// smallest: the `defaultProfiles` list of its `MARKETPLACE.md`.
  public static let profileNames = ["large", "medium", "small"]

  /// The folder of the fixture marketplace.
  public static var folder: URL {
    guard let url = Bundle.module.url(forResource: folderName, withExtension: nil) else {
      preconditionFailure("the test support has no \(folderName) resource")
    }
    return url
  }

  /// The id of the fixture marketplace: its source has no alias, thus the id
  /// is the name of the repository, here the name of the folder.
  public static let marketplaceId = folderName

  /// The marketplace source of the fixture folder.
  public static var source: MarketplaceSource {
    MarketplaceSource(fileScheme + folder.path)
  }

  /// The value of a `tools.marketplaces` key whose list is the
  /// fixture alone, in the YAML flow form, thus it fits on the line of the
  /// key at any indent: `[{url: "file:///…/ProfileMarketplace"}]`.
  public static var marketplacesYAML: String {
    "[{url: \"\(source.url)\"}]"
  }

  /// The `tools:` section of a `config.yaml` whose marketplace list is
  /// the fixture alone. A layer that holds it gives the default profiles
  /// to each load of the stack.
  ///
  /// - Parameter codeContext: The value of `tools.codeContext`, or `nil`
  ///   (the default) for no such key.
  /// - Returns: The YAML text.
  public static func toolsYAML(codeContext: Bool? = nil) -> String {
    let codeContextLine = codeContext.map { "  codeContext: \($0)\n" } ?? ""
    return "tools:\n\(codeContextLine)  marketplaces: \(marketplacesYAML)\n"
  }

  /// The profile of a name, decoded from its file in the fixture.
  ///
  /// - Parameter name: The name of the profile, such as `large`.
  /// - Returns: The profile.
  /// - Throws: The read error, or ``ProfileFileError``.
  public static func profile(named name: String) throws -> ProfileDefinition {
    let file = folder.appendingPathComponent(ProfileLayers.folderName, isDirectory: true)
      .appendingPathComponent("\(name).\(ProfileLayers.fileExtension)", isDirectory: false)
    return try ProfileLayers.profile(
      ofText: String(contentsOf: file, encoding: .utf8), name: name, path: file.path)
  }

  /// The profiles of the fixture, from the largest to the smallest.
  ///
  /// - Returns: The profiles.
  /// - Throws: What ``profile(named:)`` throws.
  public static func profiles() throws -> [ProfileDefinition] {
    try profileNames.map(profile(named:))
  }

  /// Writes a defaults layer whose `config.yaml` is ``toolsYAML(codeContext:)``
  /// into a fresh folder, and returns `base` with the key that names that
  /// folder as the defaults layer of `name`. Each load of the stack of that
  /// name then has the default profiles, and a user layer or a project
  /// layer still sets each other value.
  ///
  /// - Parameters:
  ///   - name: The bare dotfolder name of the stack.
  ///   - base: The environment otherwise. Empty by default.
  /// - Returns: `base`, with the defaults layer key added.
  /// - Throws: The directory-creation or write error.
  public static func makeDefaultsEnvironment(
    name: String, base: [String: String] = [:]
  ) throws -> [String: String] {
    try StubAgentDefaultsLayer.makeEnvironment(name: name, base: base, configYAML: toolsYAML())
  }

  /// Copies the profile files of the fixture into a `profiles` folder of
  /// a layer, for a suite of an other section whose loads need a profile
  /// whatever marketplace list a layer sets. The suites of the profiles
  /// read the fixture as a marketplace.
  ///
  /// - Parameter folder: The `profiles` folder. The call makes it.
  /// - Throws: The directory-creation or copy error.
  public static func copyProfiles(into folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let source = self.folder.appendingPathComponent(ProfileLayers.folderName, isDirectory: true)
    for file in try FileManager.default.contentsOfDirectory(
      at: source, includingPropertiesForKeys: nil)
    {
      try FileManager.default.copyItem(
        at: file, to: folder.appendingPathComponent(file.lastPathComponent, isDirectory: false))
    }
  }

  /// Writes a `config.yaml` with ``toolsYAML(codeContext:)`` into a
  /// layer folder, so each load of that layer has the default profiles.
  ///
  /// - Parameter directory: The root folder of the layer.
  /// - Throws: The directory-creation or write error.
  public static func writeConfig(in directory: URL) throws {
    try ConfigFileFixture.write(toolsYAML(), in: directory)
  }
}

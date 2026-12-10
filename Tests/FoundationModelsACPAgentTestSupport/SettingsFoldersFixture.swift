import Foundation
import FoundationModelsACPAgent
import FoundationModelsExtras

/// The one maker of the ``SettingsFolders`` of a test over a throwaway
/// custom home. Each suite that makes a `CatalogContext` or a
/// `SettingsStore` itself calls it, so no such object reads a folder in the
/// real home directory.
public enum SettingsFoldersFixture {
  /// The dotfolder name of the configuration of the settings folders. A
  /// catalog context reads only the skills and agents stacks, which do not
  /// read this name. A settings store reads the session level of a working
  /// directory in `<cwd>/.<this name>/`.
  static let dotfolderName = "catalog-test"

  /// Where the settings folders of a test get the default profiles.
  public enum DefaultProfileSource: Sendable {
    /// The `profiles` folder of the user layer holds copies of the files
    /// of the fixture marketplace.
    case userLayer

    /// A defaults layer names the fixture marketplace as the one
    /// marketplace, thus the profiles are of the marketplace layer.
    case marketplace

    /// No layer has a profile.
    case none
  }

  /// Makes settings folders over a new throwaway custom home
  /// (``AgentHomeFixture``).
  ///
  /// The agent has no compiled profile (D226). Thus by default the call
  /// copies the default profiles of the fixture marketplace
  /// (``ProfileMarketplaceFixture``) into the `profiles` folder of the user
  /// layer, so a store over these folders has a profile whatever
  /// marketplace list a level sets.
  ///
  /// - Parameters:
  ///   - label: The directory label, so a leftover directory says where it
  ///     came from.
  ///   - environment: The environment that the stacks read their defaults
  ///     layer from. Empty by default. With
  ///     ``DefaultProfileSource/marketplace``, the call adds the key of the
  ///     defaults layer of the configuration.
  ///   - profiles: Where the default profiles are. ``DefaultProfileSource/userLayer``
  ///     by default.
  /// - Returns: The settings folders.
  /// - Throws: `DotfolderNameError` when the dotfolder name is refused, or
  ///   the write error of the profiles or of the defaults layer.
  public static func make(
    label: String, environment: [String: String] = [:],
    profiles: DefaultProfileSource = .userLayer
  ) throws -> SettingsFolders {
    let environment =
      profiles == .marketplace
      ? try ProfileMarketplaceFixture.makeDefaultsEnvironment(name: dotfolderName, base: environment)
      : environment
    let settingsFolders = SettingsFolders(
      name: try DotfolderName(dotfolderName),
      home: AgentHomeFixture.make(label: "\(label)-settings"),
      environment: environment, defaultProfileListing: FakeDefaultProfileListing.fixture)
    if profiles == .userLayer,
      let folder = ProfileLayers(settingsFolders: settingsFolders).folder(of: .user)
    {
      try ProfileMarketplaceFixture.copyProfiles(into: folder)
    }
    return settingsFolders
  }

  /// The root folder of one layer of the configuration stack that
  /// `settingsFolders` gives for `workingDirectory`: the folder of the
  /// user level or of the session level of a ``SettingsStore``.
  ///
  /// - Parameters:
  ///   - source: The source of the layer, such as `.user` or `.project`.
  ///   - settingsFolders: The settings folders of the store.
  ///   - workingDirectory: The working directory of the session.
  /// - Returns: The root folder, or `nil` when the stack has no such layer.
  public static func layerRoot(
    of source: DotfolderStack.Source, in settingsFolders: SettingsFolders, workingDirectory: URL
  ) -> URL? {
    settingsFolders.stack(for: .configuration, workingDirectory: workingDirectory)
      .layers.first { $0.source == source }?.root
  }
}

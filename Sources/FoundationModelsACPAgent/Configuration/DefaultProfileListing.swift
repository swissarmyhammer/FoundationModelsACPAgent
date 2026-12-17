import Foundation
import FoundationModelsSkills
import Marketplace

/// The read of the default profiles that a marketplace states (D203, D226).
///
/// A marketplace states its default profiles in the `defaultProfiles` list
/// of the front matter of its `MARKETPLACE.md`, from the largest profile to
/// the smallest: `defaultProfiles: [xxlarge, xlarge, large, medium, small]`. Each item is the
/// id of a profile file, `profiles/<id>.yaml`. FoundationModelsMarketplaces
/// owns the read of `MARKETPLACE.md`, and the agent has no compiled list.
///
/// The agent reads the list only through this protocol, from one marketplace:
/// the first marketplace of the list that the host ships
/// (``SettingsProfileMarketplaces/defaultProfileNames(of:projectRoot:)``).
/// ``SettingsFolders/defaultProfileListing`` holds the listing of a host. A
/// test gives a fake listing.
public protocol DefaultProfileListing: Sendable {
  /// The default profiles that the marketplaces of a list state, in the order
  /// of each list.
  ///
  /// - Parameters:
  ///   - sources: The marketplace list.
  ///   - projectRoot: The folder of the project when `sources` is a project
  ///     list, or `nil` for the list of the user.
  /// - Returns: The file of each default profile. None when no marketplace
  ///   states a list, for example before the first clone.
  /// - Throws: The error of the marketplace when its list names a profile that
  ///   has no file.
  func defaultProfiles(of sources: [MarketplaceSource], projectRoot: URL?) throws
    -> [ProfileMarketplaceFile]
}

/// The listing of the production host: the read of FoundationModelsMarketplaces,
/// `ProfileMarketplaces.defaultProfiles(of:projectRoot:)`, over the skills
/// marketplace cache of the home.
///
/// The read opens no connection, so its policy has no fetch time limit (`fetchTimeout: nil`): before the first clone the marketplace has no
/// snapshot, and the listing gives no default profile.
public struct MarketplacesDefaultProfileListing: DefaultProfileListing {
  /// The layer of the profiles of each marketplace, over the cache of the home.
  private let marketplaces: ProfileMarketplaces

  /// Makes the listing over the cache of a home.
  ///
  /// - Parameters:
  ///   - cacheDirectory: The skills marketplace cache
  ///     (``AgentHome/skillsMarketplaceCacheDirectory``).
  ///   - environment: The environment that names the read-only seed folder.
  public init(cacheDirectory: URL, environment: [String: String]) {
    marketplaces = ProfileMarketplaces(
      layout: SkillMarketplaceLayout.skills, cacheDirectory: cacheDirectory,
      policy: MarketplacePolicy(fetchTimeout: nil), environment: environment)
  }

  /// The default profiles of each marketplace of `sources`, in the order of
  /// `sources` and of each list. The host gives one marketplace: the default
  /// marketplace.
  ///
  /// - Parameters:
  ///   - sources: The marketplaces.
  ///   - projectRoot: The folder of the project, or `nil`.
  /// - Returns: The files. None for a marketplace with no `defaultProfiles`
  ///   key, no `MARKETPLACE.md` or no snapshot yet, or that is off.
  /// - Throws: `MarketplaceDefaultProfilesError` when a list names a profile
  ///   that has no file, or when the key is not a list of ids.
  public func defaultProfiles(of sources: [MarketplaceSource], projectRoot: URL?) throws
    -> [ProfileMarketplaceFile]
  {
    try sources.flatMap { try marketplaces.defaultProfiles(of: $0, projectRoot: projectRoot) }
  }
}

import Foundation

/// What a person can do when the agent has no model profile: the marketplace that gives the
/// default profiles, and the profiles that a `profile` key can select now.
///
/// The default profiles come from one marketplace only, the one that the host ships
/// (``SettingsProfileMarketplaces/defaultProfileNames(of:projectRoot:)``). A `tools.marketplaces`
/// list that replaces it has no default profile, whatever the other marketplaces hold. A profile
/// of an other marketplace, of the user or of the project applies only when `profile` names it.
public struct ProfileChoices: Equatable, Sendable {
  /// The URL of the marketplace that gives the default profiles, as `tools.marketplaces` states
  /// it, or `nil` when the host ships no marketplace.
  public let defaultMarketplace: String?

  /// The names of the profiles that the layers have now and that decode.
  public let found: [String]

  /// Makes the choices.
  ///
  /// - Parameters:
  ///   - defaultMarketplace: The URL of the marketplace of the default profiles, or `nil`.
  ///   - found: The names of the profiles that the layers have.
  public init(defaultMarketplace: String?, found: [String]) {
    self.defaultMarketplace = defaultMarketplace
    self.found = found
  }

  /// The dotted key of the marketplace list in a `config.yaml`.
  private static let marketplacesKey = MarketplacesSettingKey.keyPath.joined(
    separator: LoadedConfiguration.keyPathSeparator)

  /// The source of the default profiles, for the message of a load with no profile.
  var sourceOfDefaults: String {
    guard let defaultMarketplace else {
      return "this agent ships no marketplace of default profiles"
    }
    return "the default profiles come only from the marketplace \"\(defaultMarketplace)\" of "
      + "\"\(Self.marketplacesKey)\", after its first clone"
  }

  /// Each way that gives the agent a profile, for the fix of a load with no profile: the
  /// marketplace of the default profiles back in the list, or a profile selected by its name.
  var advice: String {
    let selection =
      "select a profile by its name with \"\(AgentConfiguration.CodingKeys.profile.stringValue): <name>\" "
      + "in \(ConfigurationLoader.configFileName)"
    let select =
      found.isEmpty
      ? "save a profile file with \"acp-agent profiles save\" and \(selection) (no profile is found now)"
      : "\(selection) (the profiles found are: \(found.joined(separator: ", ")))"
    guard let defaultMarketplace else {
      return select
    }
    return "list the marketplace \"\(defaultMarketplace)\" in \"\(Self.marketplacesKey)\", turned on, "
      + "and start the agent with the network on, so that it clones the marketplace; or \(select)"
  }
}

/// The fallback profile that a host gives to ``RoutedACPAgent``: the profile
/// of each session load where no layer sets `profile`, or where the name is
/// unknown (D203).
public enum FallbackProfile: Sendable, Equatable {
  /// The agent makes the choice at its launch: the sync of the marketplaces,
  /// then the fit (``SettingsProfileMarketplaces/firstModelChoice(cwd:using:launch:stores:)``).
  case chooseAtLaunch

  /// The host made the choice before the agent, so the agent makes no second
  /// choice. The value is the chosen name, or `nil` when the marketplace
  /// states no default profile.
  case chosen(String?)
}

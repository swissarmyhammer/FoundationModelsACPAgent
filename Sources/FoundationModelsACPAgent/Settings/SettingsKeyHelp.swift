/// The help of the keys of the settings that have their own rules. A model reads it in the
/// description of the mutation `updateSetting` of the group `settings` of the `graphql` tool, so
/// it learns what a key takes before it changes the key.
enum SettingsKeyHelp {
  /// The help of the keys, in one text: the model profile, the recap of a session, the
  /// Spotlight index, the cluster, the status line, and the profiles. The help of each key is
  /// next to the type of that key.
  static let text = """
    Select a model profile with the id profile and the name of a profile, such as "large" or "small"; \
    the group `profiles` gives the profiles, and a change applies at the next launch. The id sessions.recap takes true or \
    false: \(SessionsConfiguration.recapDescription) \
    \(SpotlightConfiguration.help) \
    \(ClusterConfiguration.help) \
    \(StatusLineConfiguration.help) \
    \(ProfilesConfiguration.help) \
    The reasoning effort of a session is not a setting: read and change it with the `sessions` tool, \
    the operation `edit session` with `reasoningEffort` and one of the levels of the model of the \
    session; the change applies from the next turn.
    """
}

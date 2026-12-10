import FoundationModelsRouter

/// The readable failure of the agent's profile resolution.
///
/// Router's `ResolutionFailure` — the error `resolve` throws when no
/// candidate set fits — is internal, so the resolve path catches
/// `any Error` and carries the underlying message here, next to the name
/// of the profile that did not resolve.
public struct ProfileResolutionError: Error, Equatable, Sendable, CustomStringConvertible {
  /// The name of the profile that did not resolve, or `nil` when no profile
  /// is selected and there is no default profile.
  public let profileName: String?

  /// The message of the underlying failure.
  public let underlyingMessage: String

  /// A human-readable reason that names the profile and the cause.
  public var description: String {
    guard let profileName else {
      return "no profile is selected, and the marketplaces state no default profile: \(underlyingMessage)"
    }
    return "profile \"\(profileName)\" did not resolve: \(underlyingMessage)"
  }

  /// The message of a profile that no layer has a file of (D226).
  static let unavailableMessage =
    "no layer has a file of the profile, and no layer has a file of the fallback profile. "
    + "The default profiles are in the profiles folder of the skills marketplace "
    + "(tools.marketplaces), and the agent reads them after the first clone of the "
    + "marketplace. Check the network and the marketplace list, or save a profile file in the "
    + "profiles folder of the user settings."
}

extension ProfileConfiguration {
  /// Resolves the selected profile (``definition``) to a resident profile
  /// through `Router.resolve(profile:reporting:)`.
  ///
  /// Every failure — Router's internal `ResolutionFailure` and each
  /// download or load error alike — is caught as `any Error` and
  /// reported as one readable ``ProfileResolutionError``. A profile with
  /// no definition (``isUnavailable``) does not resolve: the agent has no
  /// compiled profile to use in its place (D226).
  ///
  /// - Parameters:
  ///   - router: The router that resolves the profile and owns its
  ///     residency.
  ///   - reporting: The UI-bindable progress the resolution drives.
  /// - Returns: The resolved, resident profile. The caller must hold it
  ///   strongly: every `RoutedModel` holds its owning profile weakly.
  /// - Throws: ``ProfileResolutionError`` for every resolution failure,
  ///   and for a profile that is not available.
  public func resolveResident(
    router: Router,
    reporting: ResolutionProgress
  ) async throws(ProfileResolutionError) -> LanguageModelProfile {
    guard let definition else {
      throw ProfileResolutionError(
        profileName: name, underlyingMessage: ProfileResolutionError.unavailableMessage)
    }
    do {
      return try await router.resolve(profile: definition, reporting: reporting)
    } catch {
      throw ProfileResolutionError(
        profileName: definition.name,
        underlyingMessage: String(describing: error))
    }
  }
}

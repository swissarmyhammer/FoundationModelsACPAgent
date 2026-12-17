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

  /// Why this Mac is not supported, when that is why there is no profile: no
  /// default profile fits it (``DefaultProfileChoice/notSupported(_:)``).
  /// Else `nil`. A client that gets this error at the start of the agent
  /// shows ``MacNotSupported/message`` in place of a local model.
  public let notSupported: MacNotSupported?

  /// Makes the error.
  ///
  /// - Parameters:
  ///   - profileName: The name of the profile that did not resolve, or `nil`.
  ///   - underlyingMessage: The message of the underlying failure.
  ///   - notSupported: Why this Mac is not supported. The default is `nil`:
  ///     the failure has an other cause.
  init(profileName: String?, underlyingMessage: String, notSupported: MacNotSupported? = nil) {
    self.profileName = profileName
    self.underlyingMessage = underlyingMessage
    self.notSupported = notSupported
  }

  /// A human-readable reason that names the profile and the cause.
  public var description: String {
    guard let profileName else {
      return "no profile is selected, and there is no default profile: \(underlyingMessage)"
    }
    return "profile \"\(profileName)\" did not resolve: \(underlyingMessage)"
  }

  /// The error of a profile that no layer has a file of (D226).
  ///
  /// The text comes from ``ProfileChoices``, the one source of the text of an
  /// agent with no profile: the cause (``ProfileChoices/cause``), then what to
  /// do (``ProfileChoices/advice``). It says that no layer has a file of the
  /// profile only when a profile has a name. A load with no selected profile
  /// and no default profile has no such name, and no fallback profile.
  ///
  /// - Parameters:
  ///   - name: The name of the profile, or `nil` when no profile is selected
  ///     and there is no default profile.
  ///   - choices: What can give a profile, or `nil` for a profile that no
  ///     loader read: the cause is then not known.
  /// - Returns: The error.
  static func unavailable(name: String?, choices: ProfileChoices?) -> ProfileResolutionError {
    let parts = [
      name.map { _ in "no layer has a file of the profile" },
      choices?.cause ?? "no profile file was read",
      choices?.advice,
    ]
    return ProfileResolutionError(
      profileName: name, underlyingMessage: parts.compactMap(\.self).joined(separator: "; "),
      notSupported: choices?.notSupported)
  }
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
      throw ProfileResolutionError.unavailable(name: name, choices: choices)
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

import Foundation

/// The default profile of this Mac: what a load uses when no layer sets
/// `profile`, and when the `profile` name names no profile of a layer
/// (decision D203).
///
/// ``SettingsProfileMarketplaces/defaultProfileChoice(among:using:from:)``
/// makes the choice from the fit of each default profile. A host makes it one
/// time, before the first load, because the read of a fit is async and a load
/// is not. It gives the choice to the loader
/// (``ConfigurationLoader/defaultProfile``), to the settings store
/// (``SettingsStore/defaultProfile``) or to the agent (``FallbackProfile``).
public enum DefaultProfileChoice: Sendable, Equatable {
  /// The default profile of this name: the largest default profile that fits
  /// this Mac.
  case profile(String)

  /// The marketplaces state no default profile, for example before the first
  /// clone of the marketplace of the default profiles (D226).
  /// ``ProfileChoices`` tells a person why, and what to do.
  case noDefaultProfile

  /// No default profile fits this Mac: this Mac is not supported. The agent
  /// starts no local model. A person can still select a profile by its name.
  case notSupported(MacNotSupported)

  /// The name of the default profile, or `nil` when there is none.
  public var name: String? {
    guard case .profile(let name) = self else {
      return nil
    }
    return name
  }

  /// Why this Mac is not supported, or `nil` when it is, and when the
  /// marketplaces state no default profile.
  public var notSupported: MacNotSupported? {
    guard case .notSupported(let reason) = self else {
      return nil
    }
    return reason
  }
}

/// Why this Mac is not supported: no default profile fits it, not even the
/// smallest. A client shows ``message`` in place of a local model.
///
/// Each figure comes from the fit estimate of the smallest default profile
/// (``ProfileFitReport``): the agent states no memory size of its own.
public struct MacNotSupported: Sendable, Equatable {
  /// The name of the smallest default profile: the last name of the
  /// `defaultProfiles` list of the marketplace.
  public let smallestProfile: String

  /// The memory that this Mac has for its models, in bytes: the budget of
  /// the estimate (``ProfileFitReport/budgetBytes``), which is the GPU
  /// working set that macOS reports. It is less than the memory of the Mac.
  public let memoryBytes: Int64

  /// The memory that ``smallestProfile`` needs for its models at
  /// ``contextTokens``, in bytes (``ProfileFitReport/requiredBytes``). It is
  /// more than ``memoryBytes``.
  public let requiredBytes: Int64

  /// The context window of ``requiredBytes``, in tokens: the smallest window
  /// of a default profile (``ProfileFitReport/contextTokens``), or `nil` when
  /// the estimate gives none.
  public let contextTokens: Int?

  /// Makes the reason.
  ///
  /// - Parameters:
  ///   - smallestProfile: The name of the smallest default profile.
  ///   - memoryBytes: The memory that this Mac has for its models.
  ///   - requiredBytes: The memory that the profile needs.
  ///   - contextTokens: The context window of that need, or `nil`.
  public init(smallestProfile: String, memoryBytes: Int64, requiredBytes: Int64, contextTokens: Int? = nil) {
    self.smallestProfile = smallestProfile
    self.memoryBytes = memoryBytes
    self.requiredBytes = requiredBytes
    self.contextTokens = contextTokens
  }

  /// The reason of a report of a default profile that does not fit, or `nil`
  /// when the report is no verdict: the profile fits, or the estimate cannot
  /// compute what it needs (``ProfileFitReport/unknownNeedReason``).
  ///
  /// - Parameters:
  ///   - report: The fit of the smallest default profile.
  ///   - profile: The name of that profile.
  init?(_ report: ProfileFitReport, of profile: String) {
    guard !report.fits, let requiredBytes = report.requiredBytes else {
      return nil
    }
    self.init(
      smallestProfile: profile, memoryBytes: report.budgetBytes, requiredBytes: requiredBytes,
      contextTokens: report.contextTokens)
  }

  /// The bytes of one gigabyte, as each figure of ``message`` is stated.
  private static let bytesPerGigabyte = 1_073_741_824.0

  /// How a figure in gigabytes is written.
  private static let gigabyteFormat = "%.1f GB"

  /// One figure of bytes as a person reads it, in gigabytes.
  ///
  /// - Parameter bytes: The figure.
  /// - Returns: The text, for example `7.2 GB`.
  private static func gigabytes(_ bytes: Int64) -> String {
    String(format: gigabyteFormat, Double(bytes) / bytesPerGigabyte)
  }

  /// The two figures as one clause, with no capital and no full stop, for a
  /// longer sentence (``ProfileChoices/cause``).
  var clause: String {
    "this Mac is not supported: the smallest default profile, \"\(smallestProfile)\", needs "
      + "\(Self.gigabytes(requiredBytes)) of memory for its models, and this Mac has "
      + "\(Self.gigabytes(memoryBytes)) for them"
  }

  /// What a client shows a person: that this Mac is not supported, what the
  /// smallest default profile needs, and what this Mac has.
  public var message: String {
    "This Mac is not supported. The smallest default profile, \"\(smallestProfile)\", needs "
      + "\(Self.gigabytes(requiredBytes)) of memory for its models, and this Mac has "
      + "\(Self.gigabytes(memoryBytes)) for them."
  }
}

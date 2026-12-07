import Foundation
import FoundationModelsExtras
import FoundationModelsRouter

/// The names of the default profiles, and the choice of the fallback
/// profile (D203, D226).
///
/// The agent has no compiled profile. The default profiles `large`,
/// `medium` and `small` are files in the `profiles` folder of the skills
/// marketplace (``SettingsProfileMarketplaces``), the lowest layer of the profiles
/// (``ProfileLayers``). This type holds only their names, their order, the
/// memory of the Mac that each one is for, and the rule that chooses one of
/// them.
public enum DefaultProfiles {
  /// The name of the largest default profile, the first of ``names``.
  static let largestName = "large"

  /// The name of the profile of a configuration that a caller makes in
  /// code (`ProfileConfiguration()`): `large`. A load where no layer sets
  /// `profile` does not use it: it uses the choice of
  /// ``fallbackName(using:from:)``.
  public static let defaultName = largestName

  /// The name of the smallest default profile. It is the choice of
  /// ``fallbackName(using:from:)`` when no fit can be read.
  public static let smallestName = "small"

  /// The name of the default profile between `large` and `small`.
  static let mediumName = "medium"

  /// The names of the default profiles, from the largest to the smallest.
  /// A list shows the profiles in this order.
  public static let names = [largestName, mediumName, smallestName]

  /// The memory of the Mac that each default profile is for, by name. The
  /// profile files do not hold it, because Router's profile has no such
  /// key; the description of each file names the same memory.
  private static let targetMemories = [
    largestName: "48 GB or more",
    mediumName: "32 GB",
    smallestName: "16 GB or 24 GB",
  ]

  /// The memory of the Mac that a default profile is for, such as
  /// "32 GB".
  ///
  /// - Parameter name: The name of the profile.
  /// - Returns: The memory, or `nil` when no default profile has the name.
  public static func targetMemory(of name: String) -> String? {
    targetMemories[name]
  }

  /// The name of the fallback profile: the profile that a load uses when
  /// no layer sets `profile`, and when the `profile` name of the settings
  /// names no profile of a layer.
  ///
  /// The choice is the first default profile, in the order of ``names``,
  /// whose fit says that it fits (decision D203). The default profiles are
  /// files of the marketplace layer, and a file of the user or the project
  /// with a default name takes the place of the marketplace file.
  /// The fit includes the minimum context window of Router. When no fit can
  /// be read (there is no source, no default profile is in `profiles`, each
  /// estimate fails, or the task is cancelled), the choice is
  /// ``smallestName`` (D203 (d)).
  ///
  /// This is the one choice of the fallback. Each caller that needs the
  /// fallback calls this function: the agent, with its router, and the
  /// `acp-agent` CLI. The read of a fit is async and a load is not, thus a
  /// caller makes the choice before the load and gives the name to the
  /// loader (``ConfigurationLoader/fallbackProfileName``) or to the
  /// settings store (``SettingsStore/fallbackProfileName``).
  ///
  /// - Parameters:
  ///   - source: The source of the fit of a profile, or `nil` when no fit
  ///     can be read.
  ///   - profiles: The available profiles (``ProfileLayers/list(cwd:)``).
  ///     A profile whose name is not in ``names`` is not a choice.
  /// - Returns: The name of a default profile.
  public static func fallbackName(
    using source: (any ProfileFitEstimating)?, from profiles: [ProfileDefinition]
  ) async -> String {
    guard let source else {
      return smallestName
    }
    for name in names {
      guard let profile = profiles.first(where: { $0.name == name }) else {
        continue
      }
      let report = await source.fitReport(of: profile)
      if Task.isCancelled {
        return smallestName
      }
      if report.fits {
        return name
      }
    }
    return smallestName
  }
}

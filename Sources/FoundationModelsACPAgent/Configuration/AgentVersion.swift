import Foundation

/// A text that is not a semantic version.
public enum AgentVersionError: Error, Equatable, Sendable, CustomStringConvertible {
  /// The text is not a version such as `0.1.0`. The value is the text.
  case notAVersion(String)

  /// A human-readable reason that names the text.
  public var description: String {
    switch self {
    case .notAVersion(let text):
      "\"\(text)\" is not a version: a version is numbers with dots between them, such as \"0.1.0\""
    }
  }
}

/// A semantic version of the agent, such as `0.1.0` (D226).
///
/// The `requires` key of a profile file holds the lowest version of the
/// agent that can load the profile. The agent does not list a profile whose
/// `requires` is higher than ``current``.
///
/// The compare follows Semantic Versioning 2.0.0: the numbers compare one at
/// a time as numbers, a component that the text leaves out is zero, a
/// pre-release (`1.0.0-beta.1`) is lower than its release, and the build
/// metadata after `+` has no effect. A leading `v` is accepted.
public struct AgentVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
  /// The version of this agent: ``RoutedACPAgent/buildVersion``, the
  /// version that `initialize` reports.
  public static let current: AgentVersion = {
    do {
      return try AgentVersion(parsing: RoutedACPAgent.buildVersion)
    } catch {
      preconditionFailure("the build version is not a version: \(error)")
    }
  }()

  /// The character between the numbers.
  private static let numberSeparator: Character = "."

  /// The character before the pre-release identifiers.
  private static let preReleaseSeparator: Character = "-"

  /// The character before the build metadata.
  private static let buildSeparator: Character = "+"

  /// The prefix that some people write before a version.
  private static let prefix = "v"

  /// The numbers: major, minor, patch, and each number after them.
  private let numbers: [Int]

  /// The pre-release identifiers, or none for a release.
  private let preRelease: [String]

  /// The text of the version, with no leading `v`.
  public let description: String

  /// Parses a version.
  ///
  /// - Parameter text: The text, such as `0.1.0`, `1.2`, `v1.0.0` or
  ///   `1.0.0-beta.1+build`.
  /// - Throws: ``AgentVersionError/notAVersion(_:)`` when the text is not a
  ///   version.
  public init(parsing text: String) throws(AgentVersionError) {
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    let body = trimmed.hasPrefix(Self.prefix) ? String(trimmed.dropFirst()) : trimmed
    let release = body.split(separator: Self.buildSeparator, maxSplits: 1).first.map(String.init) ?? ""
    let parts = release.split(
      separator: Self.preReleaseSeparator, maxSplits: 1, omittingEmptySubsequences: false)
    let numberText = parts.first.map(String.init) ?? ""
    let numbers = numberText.split(separator: Self.numberSeparator, omittingEmptySubsequences: false)
      .map { Int($0) }
    guard !numbers.isEmpty, numbers.allSatisfy({ ($0 ?? -1) >= 0 }) else {
      throw .notAVersion(text)
    }
    let preRelease = parts.count > 1 ? parts[1].split(separator: Self.numberSeparator).map(String.init) : []
    guard parts.count == 1 || !preRelease.isEmpty else {
      throw .notAVersion(text)
    }
    self.numbers = numbers.compactMap { $0 }
    self.preRelease = preRelease
    description = body
  }

  /// Two versions are equal when they compare equal: `1.2` equals `1.2.0`,
  /// and the build metadata has no effect.
  public static func == (lhs: AgentVersion, rhs: AgentVersion) -> Bool {
    !(lhs < rhs) && !(rhs < lhs)
  }

  /// Hashes the parts that the compare reads: the numbers with no trailing
  /// zero, and the pre-release identifiers.
  ///
  /// - Parameter hasher: The hasher.
  public func hash(into hasher: inout Hasher) {
    var significant = numbers
    while significant.last == 0 {
      significant.removeLast()
    }
    hasher.combine(significant)
    hasher.combine(preRelease)
  }

  /// Compares two versions by the rules of Semantic Versioning.
  public static func < (lhs: AgentVersion, rhs: AgentVersion) -> Bool {
    let count = max(lhs.numbers.count, rhs.numbers.count)
    for index in 0..<count {
      let left = lhs.number(at: index)
      let right = rhs.number(at: index)
      if left != right {
        return left < right
      }
    }
    return Self.preReleaseIsLower(lhs.preRelease, than: rhs.preRelease)
  }

  /// The number at a position, or zero when the text leaves it out.
  ///
  /// - Parameter index: The position: 0 is the major number.
  /// - Returns: The number.
  private func number(at index: Int) -> Int {
    index < numbers.count ? numbers[index] : 0
  }

  /// Tells if the pre-release identifiers of a version give a lower version
  /// than other identifiers of the same numbers.
  ///
  /// - Parameters:
  ///   - lhs: The identifiers of the left version; none for a release.
  ///   - rhs: The identifiers of the right version; none for a release.
  /// - Returns: `true` when the left version is lower.
  private static func preReleaseIsLower(_ lhs: [String], than rhs: [String]) -> Bool {
    switch (lhs.isEmpty, rhs.isEmpty) {
    case (true, _):
      return false
    case (false, true):
      return true
    case (false, false):
      for (left, right) in zip(lhs, rhs) where left != right {
        return identifier(left, isLowerThan: right)
      }
      return lhs.count < rhs.count
    }
  }

  /// Compares two pre-release identifiers: numbers compare as numbers, a
  /// number is lower than a word, and words compare as text.
  ///
  /// - Parameters:
  ///   - left: The left identifier.
  ///   - right: The right identifier.
  /// - Returns: `true` when the left identifier is lower.
  private static func identifier(_ left: String, isLowerThan right: String) -> Bool {
    switch (Int(left), Int(right)) {
    case (let leftNumber?, let rightNumber?):
      return leftNumber < rightNumber
    case (.some, nil):
      return true
    case (nil, .some):
      return false
    case (nil, nil):
      return left < right
    }
  }
}

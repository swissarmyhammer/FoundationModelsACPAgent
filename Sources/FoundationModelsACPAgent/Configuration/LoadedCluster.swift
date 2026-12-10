import Foundation

/// What one read of the `cluster:` section of the user level gives
/// (``ConfigurationLoader/loadUserCluster()``): the section for the Router,
/// and the warnings of the read.
///
/// A refused section never fails the read (card ^m9df7c5): the section is
/// then the default section (the cluster off) for that start, and
/// ``warnings`` tells the person why.
public struct LoadedCluster: Equatable, Sendable {
  /// The section for the Router, with each login secret resolved, or the
  /// default section (the cluster off) when the read refused the section.
  public let section: ClusterConfiguration

  /// The warnings of the read, such as
  /// ``ConfigurationWarning/otherItemSecret(keyPath:reference:ownItem:)``
  /// when a login secret names the own item of another key. Empty for a
  /// section that the read did not refuse. A change of the hosts gives no
  /// warning while the cluster is not a bound kind
  /// (``SecretAddressEntry/Kind/bound``).
  public let warnings: [ConfigurationWarning]

  /// Makes a read of the section.
  ///
  /// - Parameters:
  ///   - section: The section for the Router.
  ///   - warnings: The warnings of the read.
  public init(section: ClusterConfiguration, warnings: [ConfigurationWarning] = []) {
    self.section = section
    self.warnings = warnings
  }
}

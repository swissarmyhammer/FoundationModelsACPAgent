import Foundation

/// An entry of a level whose address now is not the address that a person
/// recorded (``SecretAddressBook``, card ^m9df7c5): the entry gets no secret
/// for the load. The `problems` query of the `settings` endpoint gives it, so
/// the app can show it and let the person confirm the address
/// (``SettingsStore/secretAddressProblems(cwd:)``).
public struct SecretAddressProblem: Equatable, Sendable {
  /// The level that holds the entry.
  public let level: SettingsLevel

  /// The path of the `config.yaml` of the level.
  public let path: String

  /// The entry, with its address now.
  public let entry: SecretAddressEntry

  /// The hosts of the `cluster` section now, as the file has them, or `nil`
  /// for an entry of another kind and for a section with no `hosts` key. A
  /// person write of these hosts at `cluster.hosts` records the address
  /// (``SecretAddressWriteRecord``). While the cluster is not a bound kind
  /// (``SecretAddressEntry/Kind/bound``), no problem is of the cluster, thus
  /// this is always `nil`.
  public let hosts: [String]?

  /// The warning of the entry, which the load gives too.
  public var warning: ConfigurationWarning {
    entry.changedWarning
  }
}

extension SecretAddressEntry {
  /// The warning of this entry when its address is not the recorded
  /// address: the entry gets no secret.
  var changedWarning: ConfigurationWarning {
    .secretAddressChanged(keyPath: keyPath, kind: kind, name: name, address: address.text)
  }
}

import Foundation
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// Each `ConfiguredSecret` field of the configuration is a secret key of the `settings` engine
/// (card ^njc10r8). A new field of that type that no section declares as a secret key gives a
/// fault here, not a literal secret in a file or in a read.
@Suite struct ConfiguredSecretFieldsTests {
  /// The configuration with a value in each field that holds a ``ConfiguredSecret``: two web API
  /// keys, a stdio server with an env value, an http server with two headers, and the three
  /// passwords of the cluster. Each secret is a reference, as the engine allows.
  private static func sample() -> AgentConfiguration {
    func secret(_ name: String) -> ConfiguredSecret { ConfiguredSecret(reference: name) }
    var configuration = AgentConfiguration()
    configuration.tools.web = .enabled(
      WebToolOptions(apiKeys: [.exa: secret("web-exa"), .brave: secret("web-brave")]))
    configuration.tools.mcp = .enabled(servers: [
      MCPServerConfiguration(
        name: "local", transport: .stdio(command: "/bin/tool", args: [], env: ["T": secret("env")])),
      MCPServerConfiguration(
        name: "remote",
        transport: .http(
          url: "https://example.com/mcp",
          headers: ["A": secret("header-a"), "B": secret("header-b")])),
    ])
    configuration.cluster.password = secret("cluster-password")
    configuration.cluster.adminPassword = secret("cluster-admin")
    configuration.cluster.sshKeyPassphrase = secret("cluster-ssh")
    return configuration
  }

  /// The fields of a value that hold a ``ConfiguredSecret``, found by reflection.
  private struct Walk {
    /// The number of ``ConfiguredSecret`` values found.
    var secrets = 0

    /// The paths of the fields whose type holds a ``ConfiguredSecret`` and that are empty in the
    /// value: the sample must fill them, or the test cannot see them.
    var emptyFields: [String] = []

    /// Walks one value.
    ///
    /// - Parameters:
    ///   - value: The value.
    ///   - path: The property path of the value, for the report.
    mutating func walk(_ value: Any, at path: String) {
      if value is ConfiguredSecret {
        secrets += 1
        return
      }
      let mirror = Mirror(reflecting: value)
      if mirror.children.isEmpty, "\(type(of: value))".contains("ConfiguredSecret") {
        emptyFields.append(path)
        return
      }
      for (label, child) in mirror.children {
        walk(child, at: label.map { path + "." + $0 } ?? path)
      }
    }
  }

  /// The engine finds as many secret keys in the sample as the sample has ``ConfiguredSecret``
  /// values: a field that no section declares has a value that the engine does not find.
  @Test func eachConfiguredSecretOfTheConfigurationIsASecretKeyOfTheEngine() throws {
    let sample = Self.sample()
    var walk = Walk()
    walk.walk(sample, at: "configuration")
    let tree = try ProfileFile.tree(of: sample)

    let slots = SettingsSecretKeys.slots(in: tree, at: [])

    #expect(slots.count == walk.secrets, "slots \(slots.map(\.keyPath))")
  }

  /// The sample fills each field that can hold a ``ConfiguredSecret``, so the walk sees it.
  @Test func theSampleFillsEachFieldThatHoldsAConfiguredSecret() {
    var walk = Walk()

    walk.walk(Self.sample(), at: "configuration")

    #expect(walk.emptyFields.isEmpty, "\(walk.emptyFields)")
  }
}

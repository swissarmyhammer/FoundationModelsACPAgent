import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// Swift counts two texts with different bytes as equal when Unicode says that they are the
/// same text: the Greek question mark (U+037E) and `;`, the Kelvin sign (U+212A) and `K`, and
/// the two spellings of `\u{E9}`. A program, a server or the Keychain reads the bytes. So a
/// comparison that lets a call have something compares the bytes.
@Suite struct ExactTextTests {
  /// Two texts that Swift counts as equal and whose bytes differ.
  private static let lookAlikes = [
    ("\u{37E}", ";"),
    ("\u{212A}", "K"),
    ("\u{E9}", "e\u{301}"),
  ]

  /// A stdio server.
  private static func program(
    _ command: String, _ arguments: [String], environment: [String: ConfiguredSecret] = [:]
  ) -> MCPServerConfiguration {
    MCPServerConfiguration(
      name: "tracker", transport: .stdio(command: command, args: arguments, env: environment))
  }

  /// A server whose command, argument or URL has another spelling has another address.
  @Test(arguments: lookAlikes)
  func anotherSpellingIsAnotherAddress(one: String, other: String) {
    #expect(
      !Self.program("/bin/\(one)", []).hasSameAddress(as: Self.program("/bin/\(other)", [])))
    #expect(
      !Self.program("/bin/sh", ["ls \(one) x"])
        .hasSameAddress(as: Self.program("/bin/sh", ["ls \(other) x"])))
    #expect(
      !MCPServerConfiguration(name: "web", transport: .http(url: "https://a.test/\(one)", headers: [:]))
        .hasSameAddress(
          as: MCPServerConfiguration(
            name: "web", transport: .http(url: "https://a.test/\(other)", headers: [:]))))
  }

  /// A server whose literal environment has another spelling has another place.
  @Test(arguments: lookAlikes)
  func anotherSpellingOfAnEnvironmentValueIsAnotherPlace(one: String, other: String) {
    let first = ConfiguredSecret("a\(one)b")
    let second = ConfiguredSecret("a\(other)b")

    #expect(
      !Self.program("/bin/sh", [], environment: ["V": first])
        .hasSamePlace(as: Self.program("/bin/sh", [], environment: ["V": second])))
  }

  /// A reference with another spelling of the own item names another item.
  @Test(arguments: lookAlikes)
  func anotherSpellingOfTheOwnItemIsAnotherItem(one: String, other: String) {
    #expect(
      SecretItemName.namesOtherItem(
        "mcp.s\(one).header.k", ownItem: "mcp.s\(other).header.k"))
  }

  /// A write that changes the spelling of a reference adds a reference.
  @Test(arguments: lookAlikes)
  func anotherSpellingOfAReferenceIsANewReference(one: String, other: String) {
    func settings(_ item: String) -> YAMLValue {
      .dictionary([
        "tools": .dictionary([
          "mcp": .array([
            .dictionary([
              "name": .string("tracker"),
              "headers": .dictionary(["Authorization": .string("keychain:\(item)")]),
            ])
          ])
        ])
      ])
    }

    let added = SettingsSecretKeys.addedReferenceSlots(
      addedBy: settings("item\(one)"), to: settings("item\(other)"))

    #expect(added.count == 1)
  }

  /// A record of one spelling of a key path is not a record of another one.
  @Test(arguments: lookAlikes)
  func theRecordOfAnotherSpellingIsNotTheRecord(one: String, other: String) {
    func entry(_ name: String) -> SecretAddressEntry {
      SecretAddressEntry(
        scope: .user, keyPath: "tools.mcp.\(name)", kind: .mcpServer, name: name,
        address: SecretAddress(text: "a", facts: ["url": "a"]))
    }

    #expect(!Set([entry("s\(one)")]).contains(entry("s\(other)")))
  }

  /// A token with another spelling is not the token of a device of the user.
  @Test(arguments: lookAlikes)
  func anotherSpellingOfADeviceTokenIsExternal(one: String, other: String) {
    let info = ACPConnectionInfo(
      id: ACPConnectionId(rawValue: UUID().uuidString), bearerToken: "token\(one)")

    #expect(ConnectionTrust(credentialOf: info, userDeviceTokens: ["token\(other)"]) == .external)
  }

  /// A combining mark after the `.` makes one character of the two. The name is still the name
  /// of an item of a server, and a server with such a name still owns no item.
  @Test func aCombiningMarkAfterADotHidesNoDot() {
    #expect(SecretItemName.isOwnItemName("mcp.\u{301}s.header.k"))
    #expect(SecretItemName.mcpItemOwner("a.\u{301}b") == nil)
  }

  /// The overlap check does not sort the fields of an object value: two orders are two values,
  /// because the endpoint gets the order of the caller.
  @Test func theOverlapCheckReadsTwoFieldOrdersAsTwoArguments() {
    let refusal = OverlappingFields.refusal(
      of: #"{ a: run(w: {x: "echo", y: "rm"}) a: run(w: {y: "rm", x: "echo"}) }"#)

    #expect(refusal?.code == OverlappingFields.overlapCode)
  }

  /// The overlap check counts two spellings of an argument as two arguments, so one response
  /// key cannot hide the second one.
  @Test(arguments: lookAlikes)
  func theOverlapCheckReadsTwoSpellingsAsTwoArguments(one: String, other: String) {
    let refusal = OverlappingFields.refusal(
      of: "{ a: run(cmd: \"x \(one) y\") a: run(cmd: \"x \(other) y\") }")

    #expect(refusal?.code == OverlappingFields.overlapCode)
  }
}

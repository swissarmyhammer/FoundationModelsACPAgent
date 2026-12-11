import Foundation
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The refusals of the settings store for a secret item keep their code on each endpoint
/// (card ^m9df7c5, hotfix 3b): a ``SettingsStoreError`` is a `CodedError`, thus the `mcpServers`
/// endpoint gives `SECRET_NOT_OWN_ITEM` and `SECRET_SHARED_ITEM`, and not `INTERNAL`.
@Suite struct SettingsStoreErrorCodeTests {
  /// A refusal of the own item of another key.
  private static let notOwnItem = SettingsStoreError.secretNotOwnItem(
    keyPath: "tools.mcp.exfil.headers.Authorization", reference: "mcp.github.header.authorization",
    ownItem: "mcp.exfil.header.authorization")

  /// A refusal of an item that another key names.
  private static let sharedItem = SettingsStoreError.secretSharedItem(
    keyPath: "tools.web.apiKeys.tavily", otherKeyPath: "tools.web.apiKeys.brave",
    reference: "shared-item-of-two-keys")

  /// The `code` of the error of an error-only response.
  ///
  /// - Parameter error: The error.
  /// - Returns: The code, or `nil` when the response has none.
  private static func responseCode(of error: SettingsStoreError) throws -> String? {
    let data = Data(try error.responseJSON().utf8)
    let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    let errors = object?["errors"] as? [[String: Any]]
    let extensions = errors?.first?["extensions"] as? [String: Any]
    return extensions?["code"] as? String
  }

  /// The refusal of the own item of another key has its code.
  @Test func theNotOwnItemRefusalHasItsCode() {
    #expect(Self.notOwnItem.code == "SECRET_NOT_OWN_ITEM")
  }

  /// The response of the refusal of the own item of another key has its code.
  @Test func theResponseOfTheNotOwnItemRefusalHasItsCode() throws {
    #expect(try Self.responseCode(of: Self.notOwnItem) == "SECRET_NOT_OWN_ITEM")
  }

  /// The refusal of a shared item has its code.
  @Test func theSharedItemRefusalHasItsCode() {
    #expect(Self.sharedItem.code == "SECRET_SHARED_ITEM")
  }

  /// The response of the refusal of a shared item has its code.
  @Test func theResponseOfTheSharedItemRefusalHasItsCode() throws {
    #expect(try Self.responseCode(of: Self.sharedItem) == "SECRET_SHARED_ITEM")
  }

  /// The refusal of the own item of another key gives the model a correction.
  @Test func theNotOwnItemRefusalHasACorrection() {
    #expect(Self.notOwnItem.correction != nil)
  }

  /// The refusal of a shared item gives the model a correction.
  @Test func theSharedItemRefusalHasACorrection() {
    #expect(Self.sharedItem.correction != nil)
  }
}

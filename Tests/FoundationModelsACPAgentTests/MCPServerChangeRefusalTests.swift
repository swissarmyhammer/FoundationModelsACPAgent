import Foundation
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The refusal of a change of the MCP Trash from a child agent run is a coded error (card
/// ^vvk4y3h): the `mcpServers` endpoint gives `CHILD_RUN` with a message for a person, and not
/// `INTERNAL`.
@Suite struct MCPServerChangeRefusalTests {
  /// The refusal of the tests.
  private static let refusal = MCPServerChangeRefusal.childRun

  /// The refusal has the code of each child run refusal.
  @Test func theRefusalHasTheChildRunCode() {
    #expect(Self.refusal.code == "CHILD_RUN")
  }

  /// The refusal has the message for a person.
  @Test func theRefusalHasThePersonMessage() {
    #expect(Self.refusal.message == "A child agent run cannot change the MCP Trash.")
  }

  /// The refusal gives the model the text of the child run refusal as its correction.
  @Test func theRefusalHasTheModelCorrection() {
    #expect(Self.refusal.correction == SettingsMCPServerStorage.childRunRefusal)
  }

  /// The response of the refusal has the code of each child run refusal.
  @Test func theResponseOfTheRefusalHasTheChildRunCode() throws {
    let data = Data(try Self.refusal.responseJSON().utf8)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let errors = try #require(object["errors"] as? [[String: Any]])
    let extensions = try #require(errors.first?["extensions"] as? [String: Any])
    #expect(extensions["code"] as? String == "CHILD_RUN")
  }
}

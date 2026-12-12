import Foundation
import FoundationModels
import FoundationModelsExtras
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The rule work of the tool call that the rule gate of a session checks (``RuleGateWork``).
@Suite struct RuleGateWorkTests {
  /// The arguments of a delete of a file.
  private static let deleteArgumentsJSON = #"{"path":"/tmp/a"}"#

  /// A tool call of the model that resolves no declared operation has each fact of Rules, so a
  /// rule about a read or about a delete sees it as a rule about a change does.
  @Test
  func aToolCallThatResolvesNoOperationHasEachFactOfRules() {
    let work = RuleGateWork.work(
      ofToolCall: "unknown", argumentsJSON: Self.deleteArgumentsJSON, among: [],
      lookup: RuleGateWork.operationLookup(of: []))

    #expect(
      work
        == .toolCall(
          tool: "unknown", op: nil, argumentsJSON: Self.deleteArgumentsJSON, isReadOnly: false,
          facts: RuleWork.unknownFacts))
  }
}

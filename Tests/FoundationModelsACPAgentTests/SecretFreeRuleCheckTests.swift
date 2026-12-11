import Foundation
import Testing

@testable import FoundationModelsACPAgent

/// What the rule check of the tunnel gets of the arguments of a field.
@Suite struct SecretFreeRuleCheckTests {
  /// A text with a zero byte can be UTF-16, which the redaction does not read, so it counts
  /// as a text that hides a secret value, and never as a text with none.
  @Test(arguments: [String.Encoding.utf16BigEndian, .utf16LittleEndian])
  func aTextWithAZeroByteHidesAText(encoding: String.Encoding) throws {
    let bytes = try #require(
      #"{"input":{"headerSecrets":[{"name":"a","value":"hidden"}]}}"#.data(using: encoding))

    let redaction = SecretFreeRuleCheck.redaction(of: String(decoding: bytes, as: UTF8.self))

    #expect(redaction.hidesText)
    #expect(!redaction.argumentsJSON.utf8.contains(0))
  }

  /// A text that is not JSON cannot be searched for a secret value, so it counts as a text
  /// that hides one.
  @Test func aTextThatIsNotJSONHidesAText() {
    let redaction = SecretFreeRuleCheck.redaction(of: #"{"input":"#)

    #expect(redaction.hidesText)
  }
}

import Foundation
import FoundationModelsACP
import Logging
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The record of the date of an entry (D207 (a)) for an entry with no wire id. FoundationModelsACP
/// gives a wire id to each user message and each message between sessions, so this path only
/// comes when that rule changes. It must not be silent.
@Suite struct EntryDateRecordTests {
  /// The position of the entry in the history.
  private static let position = 4

  /// The case name of the kind of a user message.
  private static let kind = "userMessage"

  /// An entry with no wire id gets no record, and the log gets one fault with its kind and its
  /// position.
  @Test func anEntryWithNoWireIdGetsNoRecordAndAFault() async throws {
    let (update, records) = try await TelemetryCapture.run(forbidding: []) { context in
      let update = EntryDateRecord.update(
        ofEntry: .unidentified(position: Self.position), kind: Self.kind, position: Self.position,
        date: Date(timeIntervalSince1970: 0))
      return (update, context.logRecords)
    }

    #expect(update == nil)
    let faults = records.filter { $0.level == .critical }
    #expect(
      faults.map(\.metadata) == [
        [
          EntryDateRecord.LogMetadataKey.entryKind: .string(Self.kind),
          EntryDateRecord.LogMetadataKey.entryPosition: .string(String(Self.position)),
        ]
      ])
  }
}

import Foundation
import Testing

@testable import FoundationModelsACPAgent

/// The id of this Mac in the `machine` key of a schedule is a hash of the
/// hardware id (card ^6vsef6f).
@Suite struct MachineIDTests {
  /// The id of the hardware id of the tests: the first 16 hexadecimal
  /// characters of the SHA-256 of the prefix and the hardware id, from
  /// `printf '%s' '<prefix><hardware id>' | shasum -a 256`.
  private static let expectedID = "1fd55722c51618c5"

  /// One hardware id gives one id, each time.
  @Test func theIDOfAHardwareIDIsStable() {
    #expect(MachineID.id(hardwareID: ScheduleTestFiles.hardwareID) == Self.expectedID)
  }

  /// The id keeps 64 bits of the digest: 16 hexadecimal characters.
  @Test func theIDHasSixteenHexadecimalCharacters() {
    #expect(MachineID.id(hardwareID: ScheduleTestFiles.hardwareID).count == 16)
  }

  /// The id does not show the hardware id.
  @Test func theIDDoesNotHoldTheHardwareID() {
    let id = MachineID.id(hardwareID: ScheduleTestFiles.hardwareID)

    #expect(!ScheduleTestFiles.hardwareID.lowercased().contains(id))
  }

  /// A source that gives the hardware id gives the hash as the id.
  @Test func aReadGivesTheHashOfTheHardwareID() {
    let read = MachineID.read(from: FixedHardwareID(text: ScheduleTestFiles.hardwareID))

    #expect(read == .identified(Self.expectedID))
  }

  /// A source that refuses the read gives no id, with the reason in words,
  /// and never a fallback.
  @Test func aRefusedReadGivesNoIDWithTheReason() {
    let read = MachineID.read(from: FixedHardwareID(text: nil))

    #expect(read == .unavailable(reason: MachineID.unavailableReason))
  }

  /// An empty hardware id is a refusal too.
  @Test func anEmptyHardwareIDGivesNoID() {
    let read = MachineID.read(from: FixedHardwareID(text: ""))

    #expect(read == .unavailable(reason: MachineID.unavailableReason))
  }
}

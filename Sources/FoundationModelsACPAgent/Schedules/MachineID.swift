import CryptoKit
import Foundation
import IOKit

/// Gives the hardware id of this Mac: the seam of ``MachineID``.
///
/// The live source reads the `IOPlatformUUID` of the I/O Registry
/// (``IOPlatformUUIDSource``). A test gives a source with a fixed text, so
/// that no test reads the hardware id of the computer that runs it.
public protocol HardwareIDSource: Sendable {
  /// Reads the hardware id.
  ///
  /// - Returns: The hardware id, or `nil` when the system refuses the read.
  func hardwareID() -> String?
}

/// Reads the `IOPlatformUUID` property of the `IOPlatformExpertDevice`
/// service of the I/O Registry.
///
/// The read works in a sandboxed app bundle with the entitlements of the app
/// (TestudoApp session, 2026-12-07, card ^6vsef6f). A refusal gives `nil`.
struct IOPlatformUUIDSource: HardwareIDSource {
  /// The class of the I/O Registry service that holds the hardware id.
  private static let serviceClass = "IOPlatformExpertDevice"

  /// The property of the service that holds the hardware id.
  private static let propertyKey = "IOPlatformUUID"

  /// Reads the hardware id.
  ///
  /// - Returns: The `IOPlatformUUID` text, or `nil` when the service or the
  ///   property is not there, or the property is not a text.
  func hardwareID() -> String? {
    let service = IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching(Self.serviceClass))
    guard service != IO_OBJECT_NULL else { return nil }
    defer { IOObjectRelease(service) }
    let property = IORegistryEntryCreateCFProperty(
      service, Self.propertyKey as CFString, kCFAllocatorDefault, 0)
    return property?.takeRetainedValue() as? String
  }
}

/// The id of this Mac in the `machine` key of a schedule (card ^6vsef6f).
///
/// The id is a hash of the hardware id, not the hardware id itself and not a
/// random id that the app keeps (decision of the user, 2026-12-07):
///
/// - A rename of the computer keeps the id.
/// - A new Mac has its own id. The schedules of the old Mac then fire on no
///   Mac until an edit moves them, thus no schedule fires two times.
/// - A schedule file can go into git, thus the file must not show the
///   hardware id. The hash does not show it.
///
/// The computer name is a display name only, never the id.
enum MachineID {
  /// The fixed text of the app in front of the hardware id in the hash. A
  /// different app that hashes the same hardware id gets a different id.
  static let hashPrefix = "FoundationModelsACPAgent.schedules.machine:"

  /// The count of the bits of the SHA-256 digest that the id keeps: 64 bits,
  /// 16 lower-case hexadecimal characters.
  ///
  /// The source of the 64 bits is the decision of the coordinator of
  /// card ^6vsef6f (2026-12-07). The id is not the full digest of 256 bits,
  /// because the id is a text that a person reads in each schedule file. For
  /// `n` Macs of one person, the chance that two ids are the same is about
  /// `n² / 2^65`: less than 1 in 10^17 for 10 Macs.
  static let keptBitCount = 64

  /// The format of one byte of the id: two lower-case hexadecimal digits.
  private static let byteFormat = "%02x"

  /// Why no id came from a source that refused the read.
  static let unavailableReason =
    "The hardware id of this Mac (IOPlatformUUID) could not be read, thus this Mac has no "
    + "machine id, and no schedule fires on this Mac."

  /// Gives the id of the Mac with the hardware id `hardwareID`.
  ///
  /// - Parameter hardwareID: The `IOPlatformUUID` text, as the source gives
  ///   it.
  /// - Returns: The first ``keptBitCount`` bits of the SHA-256 digest of
  ///   ``hashPrefix`` and `hardwareID`, as lower-case hexadecimal text.
  static func id(hardwareID: String) -> String {
    SHA256.hash(data: Data((hashPrefix + hardwareID).utf8))
      .prefix(keptBitCount / Int(UInt8.bitWidth))
      .map { String(format: byteFormat, $0) }
      .joined()
  }

  /// Reads the id of this Mac from `source`.
  ///
  /// - Parameter source: The source of the hardware id.
  /// - Returns: The id, or why this Mac has no id. A refusal never falls
  ///   back to the computer name.
  static func read(from source: any HardwareIDSource) -> Read {
    guard let hardwareID = source.hardwareID(), !hardwareID.isEmpty else {
      return .unavailable(reason: unavailableReason)
    }
    return .identified(id(hardwareID: hardwareID))
  }

  /// The result of a read of the id of this Mac.
  enum Read: Sendable, Equatable {
    /// The id of this Mac.
    case identified(String)

    /// This Mac has no id, with the reason as a person reads it.
    case unavailable(reason: String)
  }
}

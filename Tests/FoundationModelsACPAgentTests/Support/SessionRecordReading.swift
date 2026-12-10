import ACPImport
import Foundation
import FoundationModelsACP

/// The read of the records of a session file in the import tests: the test gives the records of
/// the file, and a reader of `ACPImport` gives the updates.
enum SessionRecordReading {
  /// The updates of a Claude Code session file.
  ///
  /// - Parameter records: The records of the file, one JSON object for each line.
  /// - Returns: The updates that the reader gives.
  /// - Throws: The error of the encode or of the read.
  static func claudeCodeUpdates(of records: [[String: Any]]) throws -> [SessionUpdate] {
    try ClaudeCodeSessionReader().read(from: SessionBytes(data: lines(of: records))).updates
  }

  /// The updates of a Codex session file.
  ///
  /// - Parameter records: The records of the file, one JSON object for each line.
  /// - Returns: The updates that the reader gives.
  /// - Throws: The error of the encode or of the read.
  static func codexUpdates(of records: [[String: Any]]) throws -> [SessionUpdate] {
    try CodexSessionReader().read(from: SessionBytes(data: lines(of: records))).updates
  }

  /// The bytes of a JSON lines file.
  ///
  /// - Parameter records: The records, one JSON object for each line.
  /// - Returns: The bytes.
  /// - Throws: The error of the encode.
  private static func lines(of records: [[String: Any]]) throws -> Data {
    let lines = try records.map { record in
      String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self)
    }
    return Data(lines.joined(separator: "\n").utf8)
  }
}

/// The bytes of a session file in memory.
private struct SessionBytes: SessionByteSource {
  /// The bytes of the file.
  let data: Data

  var size: Int { data.count }

  func read(offset: Int, length: Int) throws -> Data {
    let start = min(offset, data.count)
    return data.subdata(in: start..<min(start + length, data.count))
  }
}

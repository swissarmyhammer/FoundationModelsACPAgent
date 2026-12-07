import Foundation
import FoundationModelsACP

@testable import FoundationModelsACPAgent

/// A retained history with one terminal whose output file could not be made: the write of its
/// output failed, and `AccumulatedTerminal.outputFailure` records the lost bytes.
enum FailedTerminalOutput {
  /// The start of the line that tells of the lost output, with no path.
  static let lostOutputLine = "[The output of this terminal is not complete: 5 bytes are lost"

  /// The history.
  static var history: SessionMergeEngine {
    let terminalId = TerminalId(rawValue: "terminal-1")
    let chunks = ["lost", "!"].map { text in
      SessionUpdate.terminalOutputChunk(
        TerminalOutputChunk(data: Data(text.utf8).base64EncodedString(), terminalId: terminalId))
    }
    return SessionMergeEngine(replaying: chunks) { _ in throw POSIXError(.ENOSPC) }
  }
}

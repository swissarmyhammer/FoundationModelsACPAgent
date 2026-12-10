import FoundationModelsACP

/// The text of a diff of a tool call in the model transcript of an imported session (D209, Q83):
/// a unified diff, with the path of each file in its `---` and `+++` lines.
///
/// The `ACPImport` readers (FoundationModelsACP 6c676b1) give a patch in two forms:
///
/// - The Claude Code reader gives a unified diff (`DiffPatchFormat.gitPatch`). Its text stays as
///   it is.
/// - The Codex reader gives the text of an `apply_patch` call. That text changes to a unified
///   diff: each file header gives a `---` and a `+++` line, the hunk lines stay, and the lines
///   that only start or end the patch go away.
///
/// The readers give no diff without a patch, thus such a diff has no text.
///
/// The change of an `apply_patch` text is here only until the Codex reader gives a `gitPatch`:
/// the readers belong to FoundationModelsACP (shared code first). Then this change goes away.
enum ImportedDiff {
  /// The format name of the patch of a Codex `apply_patch` call, as the Codex reader writes it.
  static let applyPatchFormat = "apply_patch"

  /// The path of the missing side of an added or a removed file in a unified diff.
  static let missingFile = "/dev/null"

  /// The `apply_patch` line that starts the update of a file, before its path.
  static let updateFileMarker = "*** Update File: "

  /// The `apply_patch` line that starts a new file, before its path.
  static let addFileMarker = "*** Add File: "

  /// The `apply_patch` line that removes a file, before its path.
  static let deleteFileMarker = "*** Delete File: "

  /// The `apply_patch` line after an update line that gives the new path of the file.
  static let moveToMarker = "*** Move to: "

  /// The `apply_patch` lines that only start or end a patch or a hunk. They have no part in a
  /// unified diff.
  static let frameLines: Set<String> = ["*** Begin Patch", "*** End Patch", "*** End of File"]

  /// The text of a diff.
  ///
  /// - Parameter diff: The diff.
  /// - Returns: The unified diff, with no newline at its end, or `nil` when the diff has no
  ///   patch.
  static func text(of diff: Diff) -> String? {
    guard let patch = diff.patch else { return nil }
    let text =
      patch.format == .unknown(applyPatchFormat) ? unified(applyPatch: patch.text) : patch.text
    return text.hasSuffix("\n") ? String(text.dropLast()) : text
  }

  /// The unified diff of the text of an `apply_patch` call.
  ///
  /// - Parameter text: The text of the patch.
  /// - Returns: The unified diff.
  static func unified(applyPatch text: String) -> String {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    return lines.indices.flatMap { index in unifiedLines(at: index, of: lines) }
      .joined(separator: "\n")
  }

  /// The unified lines of one line of an `apply_patch` text.
  ///
  /// - Parameters:
  ///   - index: The place of the line.
  ///   - lines: The lines of the patch.
  /// - Returns: The `---` and `+++` lines of a file header, no line for a frame line or a move
  ///   line, and the line itself for each other line.
  private static func unifiedLines(at index: Int, of lines: [String]) -> [String] {
    let line = lines[index]
    if let path = filePath(of: line, after: updateFileMarker) {
      let next = lines.index(after: index)
      let newPath = next < lines.endIndex ? filePath(of: lines[next], after: moveToMarker) : nil
      return ["--- \(path)", "+++ \(newPath ?? path)"]
    }
    if let path = filePath(of: line, after: addFileMarker) {
      return ["--- \(missingFile)", "+++ \(path)"]
    }
    if let path = filePath(of: line, after: deleteFileMarker) {
      return ["--- \(path)", "+++ \(missingFile)"]
    }
    guard filePath(of: line, after: moveToMarker) == nil, !frameLines.contains(line) else {
      return []
    }
    return [line]
  }

  /// The path of an `apply_patch` line that starts with a marker.
  ///
  /// - Parameters:
  ///   - line: The line.
  ///   - marker: The marker before the path.
  /// - Returns: The path, or `nil` when the line does not start with the marker.
  private static func filePath(of line: String, after marker: String) -> String? {
    guard line.hasPrefix(marker) else { return nil }
    return String(line.dropFirst(marker.count))
  }
}

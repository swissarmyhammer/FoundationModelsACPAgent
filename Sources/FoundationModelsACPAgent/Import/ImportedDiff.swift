import FoundationModelsACP

/// The text of a diff of a tool call in the model transcript of an imported session (D209, Q83).
///
/// The `ACPImport` readers of FoundationModelsACP give each patch as a git patch
/// (`DiffPatchFormat.gitPatch`), with absolute paths. Its text goes into the transcript as it is.
/// A diff with no patch text has no lines to show, so it gets a mark with the count of its
/// changes: the transcript leaves nothing out with no mark (card ^0apddfw).
enum ImportedDiff {
  /// The text of a diff.
  ///
  /// - Parameter diff: The diff.
  /// - Returns: The text of its patch with no newline at its end, or `[diff: <n> changes]` when
  ///   the diff has no patch.
  static func text(of diff: Diff) -> String {
    guard let patch = diff.patch else { return "[diff: \(diff.changes.count) changes]" }
    return patch.text.hasSuffix("\n") ? String(patch.text.dropLast()) : patch.text
  }
}

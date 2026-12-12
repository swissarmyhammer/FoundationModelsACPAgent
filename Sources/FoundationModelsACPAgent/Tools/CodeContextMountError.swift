/// An error of the mount of the code context in the registry of a session
/// (``ToolCatalog/composeCodeContext(into:context:)``).
enum CodeContextMountError: Error, CustomStringConvertible, Equatable {
  /// `CodeContextTools.make(context:graph:)` did not give exactly one
  /// operation tool. The registry mounts one tool under the noun `code`, with
  /// the group `code` of that tool, so a different list has no mount.
  case notOneOperationTool(names: [String])

  /// A human-readable description of this error.
  var description: String {
    switch self {
    case .notOneOperationTool(let names):
      return
        "the code context gave the tools \(names), not one operation tool for the noun `code`"
    }
  }
}

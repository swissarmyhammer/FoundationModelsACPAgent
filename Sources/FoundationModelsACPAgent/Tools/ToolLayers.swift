import FoundationModels
import FoundationModelsExtras

/// The layers of a tool of a session. A root tool reaches the model through decorators: the one
/// argument normalizer of Multitool (`RootToolCall`, `RootTool`) and the hosting of Extras. Code
/// that needs the tool beneath them reads it here, so it looks through each decorator in one way.
enum ToolLayers {
  /// The tool beneath each ``ToolDecorator`` of `tool`.
  ///
  /// - Parameter tool: The tool of the session.
  /// - Returns: The innermost tool, or `tool` when it is no decorator.
  static func innermost(_ tool: any FoundationModels.Tool) -> Any {
    var current: Any = tool
    while let decorator = current as? any ToolDecorator {
      current = decorator.wrapped
    }
    return current
  }

  /// The tool of type `T` beneath the decorators of `tool`.
  ///
  /// - Parameters:
  ///   - type: The type.
  ///   - tool: The tool of the session.
  /// - Returns: The tool, or `nil` when the innermost tool is of another type.
  static func innermost<T>(_ type: T.Type, in tool: any FoundationModels.Tool) -> T? {
    innermost(tool) as? T
  }
}

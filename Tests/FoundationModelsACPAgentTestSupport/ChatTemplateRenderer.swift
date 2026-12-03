import Foundation
import FoundationModels
import Jinja

/// Renders the model input of a session with the real chat template of a model family.
///
/// A scripted or stub model reads the transcript, but it does not render it with a chat template.
/// A real model does: the MLX path converts the transcript to chat messages and renders them
/// with the Jinja template of the model. A template refuses some message orders, for example
/// the Qwen templates refuse a system message that is not the first message ("System message
/// must be at the beginning."). A test renders the transcript of a session with this type to
/// see such an error with no weights.
///
/// The message conversion follows the MLX converter of FoundationModels (`TranscriptConverter`
/// of mlx-swift-lm):
/// - an `.instructions` entry is a `system` message;
/// - a `.prompt` entry is a `user` message;
/// - a `.response` entry is an `assistant` message;
/// - a `.toolCalls` entry is an `assistant` message with `tool_calls`;
/// - a `.toolOutput` entry is a `tool` message;
/// - a `.reasoning` entry and a `.data` entry give no message.
public struct ChatTemplateRenderer: Sendable {
  /// A model family that the profiles use, with its real chat template.
  public enum Family: String, CaseIterable, Sendable {
    /// Qwen 3.8 on MLX (`mlx-community/Qwen3.8-*`).
    case qwen38 = "qwen3.8"

    /// Qwen 3.6.
    case qwen36 = "qwen3.6"

    /// Qwen 3.5.
    case qwen35 = "qwen3.5"
  }

  /// The errors of a renderer.
  public enum RendererError: Error, CustomStringConvertible {
    /// The test support has no template file for the family.
    case missingTemplate(Family)

    /// A text that describes the error.
    public var description: String {
      switch self {
      case .missingTemplate(let family):
        return "The test support has no chat template \(family.rawValue).jinja."
      }
    }
  }

  /// The extension of a template file.
  private static let templateExtension = "jinja"

  /// The resource folder of the template files.
  private static let templateFolder = "ChatTemplates"

  /// The compiled template.
  private let template: Template

  /// Makes a renderer of a template text.
  ///
  /// - Parameter source: The Jinja text of the chat template.
  /// - Throws: The parse error of the template.
  public init(source: String) throws {
    template = try Template(source)
  }

  /// Makes a renderer of the real chat template of a family.
  ///
  /// - Parameter family: The family.
  /// - Throws: ``RendererError/missingTemplate(_:)``, or the read or parse error.
  public init(family: Family) throws {
    guard
      let url = Bundle.module.url(
        forResource: family.rawValue, withExtension: Self.templateExtension,
        subdirectory: Self.templateFolder)
    else {
      throw RendererError.missingTemplate(family)
    }
    try self.init(source: String(contentsOf: url, encoding: .utf8))
  }

  /// Renders `transcript` as the model input of the next generation call.
  ///
  /// - Parameter transcript: The transcript of the session.
  /// - Returns: The rendered text.
  /// - Throws: The error of the template, such as the `TemplateException` of a system message
  ///   that is not first.
  public func render(_ transcript: Transcript) throws -> String {
    let context: [String: Any?] = [
      "messages": Self.messages(of: transcript),
      "tools": nil,
      "add_generation_prompt": true,
    ]
    return try template.render(
      context.mapValues { value in try Value(any: value) })
  }

  /// The chat messages of `transcript`, in the shape of a Hugging Face chat template.
  ///
  /// - Parameter transcript: The transcript.
  /// - Returns: One message for each entry that gives one.
  public static func messages(of transcript: Transcript) -> [[String: Any?]] {
    Array(transcript).compactMap(message(of:))
  }

  /// The role of each message of `transcript`, in order.
  ///
  /// - Parameter transcript: The transcript.
  /// - Returns: The roles.
  public static func roles(of transcript: Transcript) -> [String] {
    messages(of: transcript).compactMap { $0["role"] as? String }
  }

  /// The chat message of one entry.
  ///
  /// - Parameter entry: The entry.
  /// - Returns: The message, or `nil` for an entry that gives none.
  private static func message(of entry: Transcript.Entry) -> [String: Any?]? {
    switch entry {
    case .instructions(let instructions):
      return ["role": "system", "content": text(of: instructions.segments)]
    case .prompt(let prompt):
      return ["role": "user", "content": text(of: prompt.segments)]
    case .response(let response):
      return ["role": "assistant", "content": text(of: response.segments)]
    case .toolCalls(let calls):
      let toolCalls: [Any?] = calls.map { call -> Any? in
        [
          "id": call.id,
          "type": "function",
          "function": ["name": call.toolName, "arguments": call.arguments.jsonString] as [String: Any?],
        ] as [String: Any?]
      }
      return ["role": "assistant", "content": "", "tool_calls": toolCalls]
    case .toolOutput(let output):
      return ["role": "tool", "content": text(of: output.segments), "name": output.toolName]
    case .reasoning, .data:
      return nil
    @unknown default:
      return nil
    }
  }

  /// The text of `segments`: the content of each text segment and the JSON of each structured
  /// segment.
  ///
  /// - Parameter segments: The segments.
  /// - Returns: The joined text.
  private static func text(of segments: [Transcript.Segment]) -> String {
    segments.map { segment -> String in
      switch segment {
      case .text(let text): return text.content
      case .structure(let structure): return structure.content.jsonString
      default: return ""
      }
    }.joined()
  }
}

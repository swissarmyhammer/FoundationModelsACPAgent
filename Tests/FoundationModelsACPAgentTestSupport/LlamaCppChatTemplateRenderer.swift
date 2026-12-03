import Foundation
import FoundationModels
import FoundationModelsLlamaCpp
import LlamaCppTestFixtures

/// Renders the model input of a session with the jinja engine of llama.cpp and the real chat
/// template of a model family, with no weights.
///
/// A GGUF model on the llama.cpp path renders its chat with the C++ jinja engine of llama.cpp,
/// not with swift-jinja (``ChatTemplateRenderer``). The two engines can accept different input.
/// This renderer loads only the vocabulary of a vocab-only GGUF fixture of llama.cpp, and renders
/// through `LlamaTokenizer.renderChatTemplate`, the same call that the token count of a GGUF
/// model makes.
///
/// The messages are the messages of ``ChatTemplateRenderer/messages(of:)``. A llama.cpp chat
/// message has only a role and a text, so the tool calls of an assistant message are its text,
/// as JSON. The order of the roles is the same.
public struct LlamaCppChatTemplateRenderer: Sendable {
  /// A model family with a vocab-only GGUF fixture and a real chat template of llama.cpp.
  public enum Family: String, CaseIterable, Sendable {
    /// Qwen 3.5 (`ggml-vocab-qwen35.gguf`, `Qwen3.5-4B.jinja`).
    case qwen35 = "qwen3.5"

    /// The name of the vocab-only GGUF fixture, after `ggml-vocab-`.
    var vocabularyName: String {
      switch self {
      case .qwen35: return "qwen35"
      }
    }

    /// The name of the chat template fixture, with no extension.
    var templateName: String {
      switch self {
      case .qwen35: return "Qwen3.5-4B"
      }
    }
  }

  /// The errors of a renderer.
  public enum RendererError: Error, CustomStringConvertible {
    /// The model has no chat template, so the render gave no text.
    case noTemplate(Family)

    /// A text that describes the error.
    public var description: String {
      switch self {
      case .noTemplate(let family):
        return "The llama.cpp model of \(family.rawValue) has no chat template."
      }
    }
  }

  /// The family.
  private let family: Family

  /// The tokenizer of the vocab-only model, with the chat template of the family.
  private let tokenizer: LlamaTokenizer

  /// Makes a renderer of a family.
  ///
  /// - Parameter family: The family.
  /// - Throws: The error of a fixture that is missing or does not load.
  public init(family: Family) throws {
    self.family = family
    let template = try String(
      contentsOf: LlamaCppTestFixtures.templateURL(named: family.templateName), encoding: .utf8)
    let model = try LlamaLanguageModel(
      gguf: LlamaCppTestFixtures.vocabURL(named: family.vocabularyName), chatTemplate: template)
    tokenizer = try model.tokenizer()
  }

  /// Renders `transcript` as the model input of the next generation call.
  ///
  /// - Parameter transcript: The transcript of the session.
  /// - Returns: The rendered text.
  /// - Throws: The error of the template, such as a system message that is not first, or
  ///   ``RendererError/noTemplate(_:)``.
  public func render(_ transcript: Transcript) throws -> String {
    let messages = ChatTemplateRenderer.messages(of: transcript).map { message in
      LlamaChatMessage(role: message["role"] as? String ?? "", content: Self.text(of: message))
    }
    guard let text = try tokenizer.renderChatTemplate(messages, reasoning: false) else {
      throw RendererError.noTemplate(family)
    }
    return text
  }

  /// The text of a chat message: its content, then the JSON of its tool calls.
  ///
  /// - Parameter message: The message of ``ChatTemplateRenderer/messages(of:)``.
  /// - Returns: The text.
  private static func text(of message: [String: Any?]) -> String {
    let content = (message["content"] ?? nil) as? String ?? ""
    guard let calls = (message["tool_calls"] ?? nil) as? [Any?],
      let data = try? JSONSerialization.data(withJSONObject: calls.map { $0 ?? NSNull() }),
      let json = String(data: data, encoding: .utf8)
    else {
      return content
    }
    return content + json
  }
}

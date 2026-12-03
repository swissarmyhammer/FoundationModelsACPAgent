import Foundation
import FoundationModels

/// The check of the input of each pass of a scripted model with real chat templates.
///
/// A real model renders its transcript and the new prompt with its chat template before each
/// answer, and a template can refuse the input, for example the Qwen templates refuse a system
/// message that is not first. The scripted model reads no template, so a test with it does not
/// see that error. With this check, each pass of the scripted model renders its input with each
/// template of the check, and a refused render fails the pass with the error of the template,
/// as the real model fails.
///
/// ```swift
/// let loader = makeScriptedModelLoader(script: script, templateCheck: try .allFamilies())
/// ```
public struct ChatTemplateCheck: Sendable {
  /// The swift-jinja renderers (the MLX path).
  private let renderers: [ChatTemplateRenderer]

  /// The llama.cpp renderers (the GGUF path).
  private let llamaCppRenderers: [LlamaCppChatTemplateRenderer]

  /// Makes a check with the templates of some families.
  ///
  /// - Parameters:
  ///   - families: The families of the MLX path (swift-jinja).
  ///   - llamaCppFamilies: The families of the llama.cpp path.
  /// - Throws: The error of a template or a vocab fixture that does not load.
  public init(
    families: [ChatTemplateRenderer.Family],
    llamaCppFamilies: [LlamaCppChatTemplateRenderer.Family]
  ) throws {
    renderers = try families.map { try ChatTemplateRenderer(family: $0) }
    llamaCppRenderers = try llamaCppFamilies.map { try LlamaCppChatTemplateRenderer(family: $0) }
  }

  /// A check with each family of both paths.
  ///
  /// - Returns: The check.
  /// - Throws: The error of a template or a vocab fixture that does not load.
  public static func allFamilies() throws -> ChatTemplateCheck {
    try ChatTemplateCheck(
      families: ChatTemplateRenderer.Family.allCases,
      llamaCppFamilies: LlamaCppChatTemplateRenderer.Family.allCases)
  }

  /// Renders `transcript` with each template of the check.
  ///
  /// - Parameter transcript: The input of a model call.
  /// - Throws: The error of the first template that refuses the input.
  public func check(_ transcript: Transcript) throws {
    for renderer in renderers {
      _ = try renderer.render(transcript)
    }
    for renderer in llamaCppRenderers {
      _ = try renderer.render(transcript)
    }
  }

  /// Renders the input of one pass: the entries before the pass, then the prompt of the pass as
  /// a user message.
  ///
  /// - Parameters:
  ///   - prompt: The prompt of the pass.
  ///   - entries: The entries before the pass.
  /// - Throws: The error of the first template that refuses the input.
  public func check(passOf prompt: String, after entries: [Transcript.Entry]) throws {
    let promptEntry = Transcript.Entry.prompt(
      Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: prompt))]))
    try check(Transcript(entries: entries + [promptEntry]))
  }
}

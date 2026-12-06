import Foundation
import FoundationModelsExtras

/// What the operations of ``ModelsTool`` work on: the engine of the `models`
/// endpoint, and the folder of the session.
struct ModelsToolContext: Sendable {
  /// The reads and the changes of the `models` endpoint.
  let engine: ModelsEngine

  /// The folder of the session. Its project layer is the project layer of each
  /// operation, because an operation has no `cwd`.
  let sessionDirectory: URL

  /// Each profile of the session, as `list profiles` gives it.
  ///
  /// - Returns: The profiles, in the order of the endpoint.
  /// - Throws: What the store throws for a level file.
  func profiles() async throws -> [ModelsToolProfile] {
    try await engine.profiles(cwd: sessionDirectory).map(ModelsToolProfile.init)
  }

  /// One profile of the session, as `show profile` gives it.
  ///
  /// - Parameter id: The id of the profile.
  /// - Returns: The profile.
  /// - Throws: ``ModelsGraphError/unknownProfile(id:)`` when no profile has the
  ///   id, or what the store throws.
  func profile(_ id: String) async throws -> ModelsToolProfileDetails {
    guard let profile = try await engine.profile(named: id, cwd: sessionDirectory) else {
      throw ModelsGraphError.unknownProfile(id: id)
    }
    return ModelsToolProfileDetails(
      profile, content: try await profile.readContent(),
      diagnostics: engine.diagnostics(of: profile))
  }
}

extension ModelsGraphProfileLayerName {
  /// The other name of the user layer in the tool of each catalog noun.
  private static let everywhere = "everywhere"

  /// The layer in the tool: the value of the endpoint in lower case.
  var toolText: String { rawValue.lowercased() }

  /// The layer of the `layer` text of a call of the tool. The text is the name
  /// of a layer in each case, or `everywhere` for the user layer.
  ///
  /// - Parameter toolText: The text, or `nil`.
  /// - Returns: The layer, or `nil` when the call has no text.
  /// - Throws: ``ModelsGraphError/invalidProfile(detail:)`` for a text that is
  ///   not a layer.
  init?(toolText: String?) throws(ModelsGraphError) {
    guard let toolText else { return nil }
    let text = toolText.lowercased()
    if text == Self.everywhere {
      self = .user
      return
    }
    guard let layer = Self.allCases.first(where: { $0.toolText == text }) else {
      throw .invalidProfile(detail: "the layer \"\(toolText)\" is not user or project")
    }
    self = layer
  }
}

import Foundation
import FoundationModelsExtras
import GraphQL
import Graphiti

// The catalog mutations of the noun `profile` on the `models` endpoint
// (D251): `addProfile`, `updateProfile` and `removeProfile`, each with one
// `input`. Each write goes to `ProfileStore`, as the writes of `saveProfile`
// and `deleteProfile` do.

// MARK: - Inputs and payload

/// The one `input` argument of a mutation (rule 7 of EXTRAS-9).
struct ModelsGraphInputArguments<Input: Codable & Sendable>: Codable, Sendable {
  /// The `input` object of the mutation.
  let input: Input
}

/// The mark of the `AddProfileInput` input object.
enum ModelsGraphAddProfile {}

/// The mark of the `UpdateProfileInput` input object.
enum ModelsGraphUpdateProfile {}

/// The `input` object of `addProfile` and of `updateProfile`: the key of the
/// profile, and the keys of its file or the full text of the file.
///
/// The two mutations have the same fields. `Mutation` is the mark that makes
/// one Swift type, thus one GraphQL type, for each of them.
struct ModelsGraphProfileInput<Mutation>: Codable, Sendable {
  /// The id of the profile: the name of its file.
  let id: ToolkitID

  /// The layer to write, or `nil`: the user layer for an add, and the layer
  /// of ``ModelsEngine/heldLayer(of:cwd:)`` for an update.
  let layer: ModelsGraphProfileLayerName?

  /// The working directory of the project layer, or `nil`.
  let cwd: String?

  /// The full text of the file, in place of the separate keys, or `nil`.
  let content: String?

  /// The `description` key, or `nil` for no change.
  let description: String?

  /// The `standard` key, or `nil` for no change.
  let standard: [Map]?

  /// The `flash` key, or `nil` for no change.
  let flash: [Map]?

  /// The `embedding` key, or `nil` for no change.
  let embedding: [Map]?

  /// The `decision` key, or `nil` for no change.
  let decision: [Map]?

  /// The `context` key, or `nil` for no change.
  let context: Int?

  /// The `decisionContext` key, or `nil` for no change.
  let decisionContext: Int?

  /// The `kvBits` key, or `nil` for no change.
  let kvBits: Int?

  /// The `cluster` key, or `nil` for no change.
  let cluster: String?

  /// The `requires` key, or `nil` for no change.
  let requires: String?

  /// The change of the profile file that the input asks for.
  ///
  /// - Returns: The full text, or the given keys.
  /// - Throws: ``ModelsGraphError/invalidProfile(detail:)`` when the input
  ///   gives `content` and a separate key.
  func fileChange() throws -> ProfileFileChange {
    guard case .dictionary(let fields) = try ProfileFile.tree(of: self) else {
      throw ConfigurationYAML.EmitError.notAMapping
    }
    let keys = fields.filter { ProfileFile.knownKeys.contains($0.key) }
    guard let content else {
      return .keys(keys)
    }
    guard keys.isEmpty else {
      throw ModelsGraphError.invalidProfile(
        detail: "content is the full text of the file, and the input also gives the keys "
          + keys.keys.sorted().joined(separator: ", ") + "; give content or the keys")
    }
    return .text(content)
  }
}

/// The `RemoveProfileInput` input object of `removeProfile`.
struct ModelsGraphRemoveProfileInput: Codable, Sendable {
  /// The id of the profile.
  let id: ToolkitID

  /// The layer to remove the file from, or `nil` for the layer of
  /// ``ModelsEngine/heldLayer(of:cwd:)``.
  let layer: ModelsGraphProfileLayerName?

  /// The working directory of the project layer, or `nil`.
  let cwd: String?
}

/// The `RemoveProfilePayload` object: what `removeProfile` removed.
struct ModelsGraphRemoveProfilePayload: Sendable {
  /// The id of the removed profile.
  let id: ToolkitID

  /// The layer that lost the file.
  let layer: ModelsGraphProfileLayerName

  /// The profile of the id that applies after the remove, or `nil` when no
  /// layer has one.
  let profile: ModelsGraphProfile?
}

// MARK: - Resolvers

extension ModelsGraphResolver {
  /// `Mutation.addProfile`.
  func addProfile(
    context: ModelsGraphContext,
    arguments: ModelsGraphInputArguments<ModelsGraphProfileInput<ModelsGraphAddProfile>>
  ) async throws -> ModelsGraphProfile {
    try Self.refuseExternal(context)
    let input = arguments.input
    return try await context.engine.addProfile(
      name: input.id.text, change: input.fileChange(), layer: input.layer ?? .user,
      cwd: Self.workingDirectory(input.cwd))
  }

  /// `Mutation.updateProfile`.
  func updateProfile(
    context: ModelsGraphContext,
    arguments: ModelsGraphInputArguments<ModelsGraphProfileInput<ModelsGraphUpdateProfile>>
  ) async throws -> ModelsGraphProfile {
    try Self.refuseExternal(context)
    let input = arguments.input
    let cwd = try Self.workingDirectory(input.cwd)
    return try await context.engine.updateProfile(
      name: input.id.text, change: input.fileChange(),
      layer: input.layer ?? context.engine.heldLayer(of: input.id.text, cwd: cwd), cwd: cwd)
  }

  /// `Mutation.removeProfile`.
  func removeProfile(
    context: ModelsGraphContext,
    arguments: ModelsGraphInputArguments<ModelsGraphRemoveProfileInput>
  ) async throws -> ModelsGraphRemoveProfilePayload {
    try Self.refuseExternal(context)
    let input = arguments.input
    let cwd = try Self.workingDirectory(input.cwd)
    let layer = input.layer ?? context.engine.heldLayer(of: input.id.text, cwd: cwd)
    try await context.engine.deleteProfile(name: input.id.text, layer: layer, cwd: cwd)
    return ModelsGraphRemoveProfilePayload(
      id: input.id, layer: layer,
      profile: try await context.engine.profile(named: input.id.text, cwd: cwd))
  }
}

// MARK: - Schema

extension ModelsGraphAPI {
  /// A root field of the schema.
  typealias RootField = FieldComponent<ModelsGraphResolver, ModelsGraphContext>

  /// The text of the description of the layer of an add.
  private static let addLayerText =
    "USER or PROJECT. Omit it for USER. PROJECT needs cwd. MARKETPLACE is read-only."

  /// The text of the description of the layer of an update or a remove.
  private static let heldLayerText =
    "USER or PROJECT, which must have a file of the profile. Omit it for the first of PROJECT (with cwd) and USER "
    + "that has one. MARKETPLACE is read-only."

  /// The text of the description of the codes of an update or a remove of a
  /// file that the layer does not have.
  private static let missingFileText =
    "NOT_FOUND when the layer has no file of the id, or PROFILE_READ_ONLY when only MARKETPLACE has one. "

  /// The text of the description of the value of a slot.
  static let slotValueText =
    "A slot is a list of models: a string owner/name[/path][@revision], or an object {repo, drafter}."

  /// The input object of `addProfile` or of `updateProfile`.
  ///
  /// - Parameters:
  ///   - mutation: The mark of the mutation.
  ///   - name: The GraphQL name of the input object.
  ///   - layerText: The description of the layer.
  ///   - omitted: What a key that the call leaves out does, as a sentence.
  ///   - text: The description of the input object.
  /// - Returns: The input object.
  static func profileInput<Mutation>(
    of mutation: Mutation.Type, as name: String, layerText: String, omitted: String, text: String
  ) -> SchemaType {
    Input(ModelsGraphProfileInput<Mutation>.self, as: name) {
      InputField("id", at: \.id).description("The id of the profile: the name of its file.")
      InputField("layer", at: \.layer).description(layerText)
      InputField("cwd", at: \.cwd).description(cwdDescription)
      InputField("content", at: \.content)
        .description("The full YAML text of the file. Give it in place of the separate keys.")
      InputField("description", at: \.description).description(
        "One sentence about the profile. " + omitted)
      InputField("standard", at: \.standard)
        .description("The models of the main work. " + slotValueText + " " + omitted)
      InputField("flash", at: \.flash).description("The fast models. " + omitted)
      InputField("embedding", at: \.embedding).description("The embedding models. " + omitted)
      InputField("decision", at: \.decision)
        .description("The models of the decisions of the router. " + omitted)
      InputField("context", at: \.context).description("The context window in tokens. " + omitted)
      InputField("decisionContext", at: \.decisionContext)
        .description("The context window of the decision model in tokens. " + omitted)
      InputField("kvBits", at: \.kvBits)
        .description("The bits of each element of the KV cache: 8 or 4. " + omitted)
      InputField("cluster", at: \.cluster)
        .description("\"off\" keeps the models of the profile on this Mac. " + omitted)
      InputField("requires", at: \.requires)
        .description(
          "The lowest agent version that can load the profile, such as \"0.1.0\". " + omitted)
    }
    .description(text)
  }

  /// The `AddProfileInput` input object.
  static func addProfileInput() -> SchemaType {
    profileInput(
      of: ModelsGraphAddProfile.self, as: "AddProfileInput", layerText: addLayerText,
      omitted: "Omit it for no key.",
      text: "A new profile: the keys of its file, or content. " + profileDefaultsText)
  }

  /// The `UpdateProfileInput` input object.
  static func updateProfileInput() -> SchemaType {
    profileInput(
      of: ModelsGraphUpdateProfile.self, as: "UpdateProfileInput", layerText: heldLayerText,
      omitted: "Omit it for no change.",
      text:
        "The changes of a profile: the keys to change, or content. A key that you omit stays. To remove a key, "
        + "give content. A change of a key writes the file again with no comment.")
  }

  /// The `RemoveProfileInput` input object.
  static func removeProfileInput() -> SchemaType {
    Input(ModelsGraphRemoveProfileInput.self, as: "RemoveProfileInput") {
      InputField("id", at: \.id).description("The id of the profile to remove.")
      InputField("layer", at: \.layer).description(heldLayerText)
      InputField("cwd", at: \.cwd).description(cwdDescription)
    }
    .description("The profile to remove, and its layer.")
  }

  /// The `RemoveProfilePayload` type.
  static func removeProfilePayloadType() -> SchemaType {
    Type(ModelsGraphRemoveProfilePayload.self, as: "RemoveProfilePayload") {
      Field("id", at: \.id).description("The id of the removed profile.")
      Field("layer", at: \.layer).description("The layer that lost the file of the profile.")
      Field("profile", at: \.profile)
        .description(
          "The profile of the id that applies after the remove, or null when no layer has one.")
    }
    .description("What removeProfile removed.")
  }

  /// The `Mutation.addProfile` field.
  static func addProfileField() -> RootField {
    Field("addProfile", at: ModelsGraphResolver.addProfile) {
      Argument("input", at: \.input).description("The new profile.")
    }
    .description(
      "Writes the file of a new profile after a check that it decodes, and gives the profile. "
        + "PROFILE_EXISTS when the layer has a file of the id: use updateProfile. " + appliesText)
  }

  /// The `Mutation.updateProfile` field.
  static func updateProfileField() -> RootField {
    Field("updateProfile", at: ModelsGraphResolver.updateProfile) {
      Argument("input", at: \.input).description("The profile and its changes.")
    }
    .description(
      "Changes the file of a profile of the layer after a check that it decodes, and gives the profile. "
        + missingFileText
        + "To change a MARKETPLACE profile, add a profile of the same id to USER or PROJECT. "
        + appliesText)
  }

  /// The `Mutation.removeProfile` field.
  static func removeProfileField() -> RootField {
    Field("removeProfile", at: ModelsGraphResolver.removeProfile) {
      Argument("input", at: \.input).description("The profile to remove.")
    }
    .description(
      "Removes the file of a profile from a layer; a lower layer with the id applies again. "
        + missingFileText + appliesText)
  }
}

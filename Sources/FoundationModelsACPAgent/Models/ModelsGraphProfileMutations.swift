import Foundation
import FoundationModelsExtras
import GraphQL
import Graphiti

// The catalog mutations of the noun `profile` on the `models` endpoint
// (D251): `addProfile`, `updateProfile` and `removeProfile`, each with one
// `input`. Each write goes to `ProfileStore`.

// MARK: - Inputs and payload

/// The one `input` argument of a mutation (rule 7 of EXTRAS-9).
struct ModelsGraphInputArguments<Input: Decodable & Sendable>: Decodable, Sendable {
  /// The `input` object of the mutation.
  let input: Input
}

/// The fields of the `input` object of `addProfile` and of `updateProfile`:
/// the key of the profile, and the keys of its file or the full text of the
/// file.
struct ModelsGraphProfileInputFields: Codable, Sendable {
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

/// An input object that has the fields of ``ModelsGraphProfileInputFields``.
///
/// Graphiti needs one Swift type for each GraphQL input type. Each such type
/// decodes `fields` from its own decoder, so the fields are written one time
/// and the GraphQL object stays flat.
protocol ModelsGraphProfileInput: Decodable, Sendable {
  /// The fields of the input object.
  var fields: ModelsGraphProfileInputFields { get }
}

/// The `AddProfileInput` input object of `addProfile`.
struct ModelsGraphAddProfileInput: ModelsGraphProfileInput {
  let fields: ModelsGraphProfileInputFields

  init(from decoder: any Decoder) throws {
    fields = try ModelsGraphProfileInputFields(from: decoder)
  }
}

/// The `UpdateProfileInput` input object of `updateProfile`.
struct ModelsGraphUpdateProfileInput: ModelsGraphProfileInput {
  let fields: ModelsGraphProfileInputFields

  init(from decoder: any Decoder) throws {
    fields = try ModelsGraphProfileInputFields(from: decoder)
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

/// What a remove of a profile did: the answer of the `remove profile`
/// operation of the `models` tool, and the removed profile that
/// `removeProfile` gives.
struct ModelsGraphRemoveProfilePayload: Sendable {
  /// The id of the removed profile.
  let id: ToolkitID

  /// The layer that lost the file.
  let layer: ModelsGraphProfileLayerName

  /// The profile of the removed file, as it was before the remove, or `nil`
  /// when the file did not decode.
  let removed: ModelsGraphProfile?

  /// The profile of the id that applies after the remove, or `nil` when no
  /// layer has one.
  let profile: ModelsGraphProfile?
}

// MARK: - The changes

/// The changes of the input objects. The mutations of the endpoint and the
/// operations of the `models` tool (``ModelsTool``) both use them.
extension ModelsEngine {
  /// Adds the profile of an input. An add with no layer writes the user layer.
  ///
  /// - Parameter input: The fields of the input.
  /// - Returns: The row of the new profile.
  /// - Throws: ``ModelsGraphError``, or what the store throws.
  func addProfile(_ input: ModelsGraphProfileInputFields) async throws -> ModelsGraphProfile {
    try await addProfile(
      name: input.id.text, change: input.fileChange(), layer: input.layer ?? .user,
      cwd: ModelsGraphResolver.workingDirectory(input.cwd))
  }

  /// Changes the profile of an input. An update with no layer writes the layer
  /// of ``heldLayer(of:cwd:)``.
  ///
  /// - Parameter input: The fields of the input.
  /// - Returns: The row of the changed profile.
  /// - Throws: ``ModelsGraphError``, or what the store throws.
  func updateProfile(_ input: ModelsGraphProfileInputFields) async throws -> ModelsGraphProfile {
    let cwd = try ModelsGraphResolver.workingDirectory(input.cwd)
    return try await updateProfile(
      name: input.id.text, change: input.fileChange(),
      layer: input.layer ?? heldLayer(of: input.id.text, cwd: cwd), cwd: cwd)
  }

  /// Removes the profile of an input. A remove with no layer writes the layer
  /// of ``heldLayer(of:cwd:)``.
  ///
  /// - Parameter input: The input.
  /// - Returns: What the remove removed, and the profile that applies after it.
  /// - Throws: ``ModelsGraphError``, or what the store throws.
  func removeProfile(_ input: ModelsGraphRemoveProfileInput) async throws
    -> ModelsGraphRemoveProfilePayload
  {
    let cwd = try ModelsGraphResolver.workingDirectory(input.cwd)
    let layer = input.layer ?? heldLayer(of: input.id.text, cwd: cwd)
    let removed = try await profile(named: input.id.text, layer: layer, cwd: cwd)
    try await deleteProfile(name: input.id.text, layer: layer, cwd: cwd)
    return ModelsGraphRemoveProfilePayload(
      id: input.id, layer: layer, removed: removed,
      profile: try await profile(named: input.id.text, cwd: cwd))
  }
}

// MARK: - Resolvers

extension ModelsGraphResolver {
  /// `Mutation.addProfile`.
  func addProfile(
    context: ModelsGraphContext,
    arguments: ModelsGraphInputArguments<ModelsGraphAddProfileInput>
  ) async throws -> ModelsGraphProfile {
    try await context.engine.addProfile(arguments.input.fields)
  }

  /// `Mutation.updateProfile`.
  func updateProfile(
    context: ModelsGraphContext,
    arguments: ModelsGraphInputArguments<ModelsGraphUpdateProfileInput>
  ) async throws -> ModelsGraphProfile {
    try await context.engine.updateProfile(arguments.input.fields)
  }

  /// `Mutation.removeProfile`: the standard `remove` of the catalog contract,
  /// which gives the removed item.
  func removeProfile(
    context: ModelsGraphContext,
    arguments: ModelsGraphInputArguments<ModelsGraphRemoveProfileInput>
  ) async throws -> ModelsGraphProfile? {
    try await context.engine.removeProfile(arguments.input).removed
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
  ///   - type: The Swift type of the input object.
  ///   - name: The GraphQL name of the input object.
  ///   - layerText: The description of the layer.
  ///   - omitted: What a key that the call leaves out does, as a sentence.
  ///   - text: The description of the input object.
  /// - Returns: The input object.
  static func profileInput<Object: ModelsGraphProfileInput>(
    _ type: Object.Type, as name: String, layerText: String, omitted: String, text: String
  ) -> SchemaType {
    Input(type, as: name) {
      InputField("id", at: \.fields.id).description("The id of the profile: the name of its file.")
      InputField("layer", at: \.fields.layer).description(layerText)
      InputField("cwd", at: \.fields.cwd).description(cwdDescription)
      InputField("content", at: \.fields.content)
        .description("The full YAML text of the file. Give it in place of the separate keys.")
      InputField("description", at: \.fields.description).description(
        "One sentence about the profile. " + omitted)
      InputField("standard", at: \.fields.standard)
        .description("The models of the main work. " + slotValueText + " " + omitted)
      InputField("flash", at: \.fields.flash).description("The fast models. " + omitted)
      InputField("embedding", at: \.fields.embedding)
        .description("The embedding models. " + omitted)
      InputField("decision", at: \.fields.decision)
        .description("The models of the decisions of the router. " + omitted)
      InputField("context", at: \.fields.context)
        .description("The context window in tokens. " + omitted)
      InputField("decisionContext", at: \.fields.decisionContext)
        .description("The context window of the decision model in tokens. " + omitted)
      InputField("kvBits", at: \.fields.kvBits)
        .description("The bits of each element of the KV cache: 8 or 4. " + omitted)
      InputField("cluster", at: \.fields.cluster)
        .description("\"off\" keeps the models of the profile on this Mac. " + omitted)
      InputField("requires", at: \.fields.requires)
        .description(
          "The lowest agent version that can load the profile, such as \"0.1.0\". " + omitted)
    }
    .description(text)
  }

  /// The `AddProfileInput` input object.
  static func addProfileInput() -> SchemaType {
    profileInput(
      ModelsGraphAddProfileInput.self, as: "AddProfileInput", layerText: addLayerText,
      omitted: "Omit it for no key.",
      text: "A new profile: the keys of its file, or content. " + profileDefaultsText)
  }

  /// The `UpdateProfileInput` input object.
  static func updateProfileInput() -> SchemaType {
    profileInput(
      ModelsGraphUpdateProfileInput.self, as: "UpdateProfileInput", layerText: heldLayerText,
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

  /// The `Mutation.addProfile` field.
  static func addProfileField() -> RootField {
    Field("addProfile", at: ModelsGraphResolver.addProfile) {
      Argument("input", at: \.input).description("The new profile.")
    }
    .description(
      "Writes the file of a new profile after a check that it decodes, and gives the profile. "
        + "PROFILE_EXISTS when the layer has a file of the id: use updateProfile. To save the values in use "
        + "now, read the row of the profile with the profile query, and give its keys (standard, flash, "
        + "embedding, decision, context, decisionContext, kvBits) as the keys of the input. " + appliesText)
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
      "Removes the file of a profile from a layer, and gives the profile of that file as it was, or null "
        + "when the file did not decode. A lower layer with the id applies again. " + missingFileText
        + appliesText)
  }
}

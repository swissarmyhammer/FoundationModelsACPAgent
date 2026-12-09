import Foundation
import FoundationModels
import FoundationModelsExtras
import Operations

// Only `Map`: `OperationDefinition` of GraphQL hides the one of Operations.
import enum GraphQL.Map

// The operations of ModelsTool. The macro `@Operation` reads only a plain
// literal as the description of a parameter, and the schema of the tool has one
// field for each name, with the text of the first operation that has it. Thus a
// parameter has the same text in each operation.
//
// Each operation states its exposure (Extras step 4). Each one is `.both` now,
// thus a model is never cut off from a profile: the `models` tool is not in the
// registry of `sah`, so the `graphql` tool has no group of the profiles yet.
// When card ^6c6gtmb gives the `profiles` group in `sah`, `add profile`,
// `edit profile`, `remove profile` and `list diagnostics` become `.graphQL`
// (the work of the person). `list profiles`, `show profile` and `list models`
// stay `.both`: a model reads the profiles that it can select and the model of
// each slot.

// MARK: - The reads

@Generable
@Operation(
  verb: "list", noun: "profiles",
  description:
    "List each model profile that loads: its layer, if it is selected and active, its download size, its disk state and if it fits this Mac.",
  exposure: .both
)
struct ListProfiles {
  @Guide(description: ListPaging.limitText)
  var limit: Int?

  @Guide(description: ListPaging.cursorText)
  var cursor: String?

  @Guide(description: ModelsGraphProfileMetadata.filterDescription)
  var filter: String?
}

extension ListProfiles {
  /// Gives one page of the profiles of the session.
  func execute(in context: ModelsToolContext) async throws -> Page<ModelsToolProfile> {
    let page = try ModelsGraphProfileMetadata.page(
      of: try await context.engine.profiles(cwd: context.sessionDirectory), filter: filter,
      request: PageRequest(size: limit, cursor: cursor), cwd: context.sessionDirectory)
    return page.map { ModelsToolProfile($0.profile) }
  }
}

@Generable
@Operation(
  verb: "show", noun: "profile",
  description:
    "Show one profile: also the path and the full text of its file, the model of each slot, the memory that it needs, its reasoning effort levels and its diagnostics.",
  exposure: .both
)
struct ShowProfile {
  @Guide(description: "The id of the profile: the name of its file, with no extension.")
  var id: String
}

extension ShowProfile {
  /// Gives the profile of ``id``. A call with no id gets the first page of
  /// `list profiles` from the shared operation tool of Extras.
  func execute(in context: ModelsToolContext) async throws -> ModelsToolProfileDetails {
    try await context.profile(id)
  }
}

@Generable
@Operation(
  verb: "list", noun: "models",
  description:
    "List the model of each slot of the selected profile (STANDARD, FLASH, EMBEDDING and DECISION): its size, its disk state and the model that runs now. It downloads and loads no model.",
  exposure: .both
)
struct ListModels {}

extension ListModels {
  /// Gives the rows of the `models` query of the endpoint, as one page: a
  /// page object has a place for the note of the ignored keys (catalog
  /// contract of Extras). The page holds each slot, thus it has no next
  /// cursor. A page size is at least 1 (`PageError.pageSizeBelowOne`), also
  /// for a profile with no slot model.
  func execute(in context: ModelsToolContext) async throws -> Page<ModelsGraphSlotModel> {
    let models = try await context.engine.slotModels()
    return try ListPaging.page(
      of: models, id: \.slot.rawValue, order: nil,
      request: PageRequest(size: max(models.count, 1), cursor: nil), list: PageList("models"))
  }
}

@Generable
@Operation(
  verb: "list", noun: "diagnostics",
  description:
    "List a finding for each profile file that does not load, in each layer, for example a file that needs a higher agent version.",
  exposure: .both
)
struct ListDiagnostics {
  @Guide(description: ListPaging.limitText)
  var limit: Int?

  @Guide(description: ListPaging.cursorText)
  var cursor: String?
}

extension ListDiagnostics {
  /// Gives one page of the findings of the `diagnostics` query of the endpoint.
  func execute(in context: ModelsToolContext) async throws -> Page<ModelsToolDiagnostic> {
    let page = try CatalogDiagnostic.page(
      of: context.engine.diagnostics(cwd: context.sessionDirectory),
      request: PageRequest(size: limit, cursor: cursor),
      list: PageList("diagnostics", parts: [context.sessionDirectory.path]))
    return page.map(ModelsToolDiagnostic.init)
  }
}

// MARK: - The changes

/// The parameters of `add profile` and of `edit profile`: the fields of
/// ``ModelsGraphProfileInputFields`` with no `cwd`.
protocol ModelsToolProfileFields {
  /// The id of the profile.
  var id: String { get }

  /// The layer to write, or `nil`.
  var layer: String? { get }

  /// The full text of the file, in place of the separate keys, or `nil`.
  var content: String? { get }

  /// The `description` key, or `nil`.
  var description: String? { get }

  /// The `standard` key, or `nil`.
  var standard: [String]? { get }

  /// The `flash` key, or `nil`.
  var flash: [String]? { get }

  /// The `embedding` key, or `nil`.
  var embedding: [String]? { get }

  /// The `decision` key, or `nil`.
  var decision: [String]? { get }

  /// The `context` key, or `nil`.
  var context: Int? { get }

  /// The `decisionContext` key, or `nil`.
  var decisionContext: Int? { get }

  /// The `kvBits` key, or `nil`.
  var kvBits: Int? { get }

  /// The `cluster` key, or `nil`.
  var cluster: String? { get }

  /// The `requires` key, or `nil`.
  var requires: String? { get }
}

extension ModelsToolProfileFields {
  /// The input of the endpoint with the values of the parameters.
  ///
  /// - Parameter sessionDirectory: The folder of the session.
  /// - Returns: The input.
  /// - Throws: ``ModelsGraphError/invalidProfile(detail:)`` for a layer or a
  ///   model that is not valid.
  func input(sessionDirectory: URL) throws -> ModelsGraphProfileInputFields {
    ModelsGraphProfileInputFields(
      id: ToolkitID(id), layer: try ModelsGraphProfileLayerName(toolText: layer),
      cwd: sessionDirectory.path, content: content, description: description,
      standard: try Self.models(standard), flash: try Self.models(flash),
      embedding: try Self.models(embedding), decision: try Self.models(decision),
      context: context, decisionContext: decisionContext, kvBits: kvBits, cluster: cluster,
      requires: requires)
  }

  /// The models of a slot as the endpoint takes them.
  ///
  /// - Parameter texts: The text of each model, or `nil`.
  /// - Returns: The text of a reference, or the object of a JSON text, for each
  ///   model.
  /// - Throws: ``ModelsGraphError/invalidProfile(detail:)`` for a text that
  ///   starts as an object and is not JSON.
  private static func models(_ texts: [String]?) throws -> [Map]? {
    try texts?.map { text in
      guard text.drop(while: \.isWhitespace).first == "{" else {
        return .string(text)
      }
      guard let object = try? JSONDecoder().decode(Map.self, from: Data(text.utf8)) else {
        throw ModelsGraphError.invalidProfile(detail: "the model \(text) is not a JSON object")
      }
      return object
    }
  }
}

@Generable
@Operation(
  verb: "add", noun: "profile",
  description:
    "Write the file of a new profile, and give the profile. Give the fields of the file, or content. To change a marketplace profile, add a profile of the same id. The change applies at the next launch of the agent.",
  exposure: .both
)
struct AddProfile: ModelsToolProfileFields {
  @Guide(description: "The id of the profile: the name of its file, with no extension.")
  var id: String
  @Guide(
    description:
      "Optional. user (for all projects) or project (the folder of this session). With no layer, add profile writes user, and edit profile and remove profile write the first of project and user that has a file of the profile. The marketplace layer is read-only."
  )
  var layer: String?
  @Guide(
    description:
      "Optional. The full YAML text of the profile file. Give it in place of each field of the file."
  )
  var content: String?
  @Guide(
    description:
      "Optional. One sentence about the profile."
  )
  var description: String?
  @Guide(
    description:
      "Optional. The models of the main work, in order. A model is the text owner/name[/path][@revision], or the JSON text of an object for a model with a drafter: {\"repo\": \"owner/name\", \"drafter\": \"owner/name\"}. A new profile must have it, or content."
  )
  var standard: [String]?
  @Guide(
    description:
      "Optional. The fast models, in the form of standard."
  )
  var flash: [String]?
  @Guide(
    description:
      "Optional. The embedding models, in the form of standard."
  )
  var embedding: [String]?
  @Guide(
    description:
      "Optional. The models of the decisions of the router, in the form of standard."
  )
  var decision: [String]?
  @Guide(
    description:
      "Optional. The context window in tokens."
  )
  var context: Int?
  @Guide(
    description:
      "Optional. The context window of the decision model in tokens."
  )
  var decisionContext: Int?
  @Guide(
    description:
      "Optional. The bits of each element of the KV cache: 8 or 4."
  )
  var kvBits: Int?
  @Guide(
    description:
      "Optional. The text off keeps the models of the profile on this Mac."
  )
  var cluster: String?
  @Guide(
    description:
      "Optional. The lowest agent version that can load the profile, such as 0.1.0."
  )
  var requires: String?
}

extension AddProfile {
  /// Adds the profile through the code of `addProfile` of the endpoint.
  func execute(in context: ModelsToolContext) async throws -> ModelsToolProfile {
    ModelsToolProfile(
      try await context.engine.addProfile(input(sessionDirectory: context.sessionDirectory)))
  }
}

@Generable
@Operation(
  verb: "edit", noun: "profile",
  description:
    "Change the given fields of a profile file, or replace its full text with content, and give the profile. A field that you omit stays. To remove a field, give content. A change of a field removes the comments of the file. The change applies at the next launch of the agent.",
  exposure: .both
)
struct EditProfile: ModelsToolProfileFields {
  @Guide(description: "The id of the profile: the name of its file, with no extension.")
  var id: String
  @Guide(
    description:
      "Optional. user (for all projects) or project (the folder of this session). With no layer, add profile writes user, and edit profile and remove profile write the first of project and user that has a file of the profile. The marketplace layer is read-only."
  )
  var layer: String?
  @Guide(
    description:
      "Optional. The full YAML text of the profile file. Give it in place of each field of the file."
  )
  var content: String?
  @Guide(
    description:
      "Optional. One sentence about the profile."
  )
  var description: String?
  @Guide(
    description:
      "Optional. The models of the main work, in order. A model is the text owner/name[/path][@revision], or the JSON text of an object for a model with a drafter: {\"repo\": \"owner/name\", \"drafter\": \"owner/name\"}. A new profile must have it, or content."
  )
  var standard: [String]?
  @Guide(
    description:
      "Optional. The fast models, in the form of standard."
  )
  var flash: [String]?
  @Guide(
    description:
      "Optional. The embedding models, in the form of standard."
  )
  var embedding: [String]?
  @Guide(
    description:
      "Optional. The models of the decisions of the router, in the form of standard."
  )
  var decision: [String]?
  @Guide(
    description:
      "Optional. The context window in tokens."
  )
  var context: Int?
  @Guide(
    description:
      "Optional. The context window of the decision model in tokens."
  )
  var decisionContext: Int?
  @Guide(
    description:
      "Optional. The bits of each element of the KV cache: 8 or 4."
  )
  var kvBits: Int?
  @Guide(
    description:
      "Optional. The text off keeps the models of the profile on this Mac."
  )
  var cluster: String?
  @Guide(
    description:
      "Optional. The lowest agent version that can load the profile, such as 0.1.0."
  )
  var requires: String?
}

extension EditProfile {
  /// Changes the profile through the code of `updateProfile` of the endpoint.
  func execute(in context: ModelsToolContext) async throws -> ModelsToolProfile {
    ModelsToolProfile(
      try await context.engine.updateProfile(input(sessionDirectory: context.sessionDirectory)))
  }
}

@Generable
@Operation(
  verb: "remove", noun: "profile",
  description:
    "Remove the file of a profile from one layer, and give the profile of the id that applies after it, if there is one. The change applies at the next launch of the agent.",
  exposure: .both
)
struct RemoveProfile {
  @Guide(description: "The id of the profile: the name of its file, with no extension.")
  var id: String
  @Guide(
    description:
      "Optional. user (for all projects) or project (the folder of this session). With no layer, add profile writes user, and edit profile and remove profile write the first of project and user that has a file of the profile. The marketplace layer is read-only."
  )
  var layer: String?
}

extension RemoveProfile {
  /// Removes the profile through the code of `removeProfile` of the endpoint.
  func execute(in context: ModelsToolContext) async throws -> ModelsToolRemoval {
    ModelsToolRemoval(
      try await context.engine.removeProfile(
        ModelsGraphRemoveProfileInput(
          id: ToolkitID(id), layer: try ModelsGraphProfileLayerName(toolText: layer),
          cwd: context.sessionDirectory.path)))
  }
}

import Foundation
import FoundationModelsExtras

// The answers of the operations of ModelsTool. Each field has the name and the
// value of the field of the `models` endpoint, and a null field is absent. Only
// `layer` is different: it is the lower case name of the layer, as the `layer`
// parameter of the tool takes it.

/// One profile in an answer of ``ModelsTool``.
struct ModelsToolProfile: Encodable, Sendable {
  let id: String
  let layer: String
  let marketplaceId: String?
  let description: String
  let selected: Bool
  let active: Bool
  let restartRequired: Bool
  let downloadBytes: Double?
  let presentBytes: Double
  let state: ModelsGraphDiskState
  let fit: ModelsGraphProfileFit
  let contextTokens: Int?
  let targetMemory: String?

  /// The answer of a row of the endpoint.
  ///
  /// - Parameter profile: The row.
  init(_ profile: ModelsGraphProfile) {
    id = profile.id.text
    layer = profile.layer.name.toolText
    marketplaceId = profile.marketplaceId?.text
    description = profile.description
    selected = profile.selected
    active = profile.active
    restartRequired = profile.restartRequired
    downloadBytes = profile.downloadBytes
    presentBytes = profile.presentBytes
    state = profile.state
    fit = profile.fit
    contextTokens = profile.contextTokens
    targetMemory = profile.targetMemory
  }
}

/// The answer of `show profile` with an id: the fields of
/// ``ModelsToolProfile``, and each other field of the profile.
struct ModelsToolProfileDetails: Encodable, Sendable {
  /// The fields that each answer with a profile has.
  let profile: ModelsToolProfile

  /// The fields that only `show profile` gives.
  let details: Details

  /// The fields that only `show profile` gives.
  struct Details: Encodable, Sendable {
    let path: String
    let content: String
    let models: [ModelsGraphProfileModel]
    let requiredBytes: Double?
    let budgetBytes: Double?
    let fitError: String?
    let reasoningEffort: ModelsGraphReasoningEffort?
    let diagnostics: [ModelsToolDiagnostic]
  }

  /// The answer of a row of the endpoint.
  ///
  /// - Parameters:
  ///   - profile: The row.
  ///   - content: The full text of the file of the profile.
  ///   - diagnostics: The findings of the id of the profile.
  init(_ profile: ModelsGraphProfile, content: String, diagnostics: [CatalogDiagnostic]) {
    self.profile = ModelsToolProfile(profile)
    details = Details(
      path: profile.path, content: content, models: profile.models,
      requiredBytes: profile.requiredBytes, budgetBytes: profile.budgetBytes,
      fitError: profile.fitError, reasoningEffort: profile.reasoningEffort,
      diagnostics: diagnostics.map(ModelsToolDiagnostic.init))
  }

  /// Writes the two groups of fields in one object.
  ///
  /// - Parameter encoder: The encoder.
  /// - Throws: The error of the encoder.
  func encode(to encoder: any Encoder) throws {
    try profile.encode(to: encoder)
    try details.encode(to: encoder)
  }
}

/// The answer of `show profile`.
enum ModelsToolShown: Encodable, Sendable {
  /// The profile of the id of the call.
  case profile(ModelsToolProfileDetails)

  /// Each profile, for a call with no id.
  case profiles([ModelsToolProfile])

  /// Writes the profile or the list, with no object around it.
  ///
  /// - Parameter encoder: The encoder.
  /// - Throws: The error of the encoder.
  func encode(to encoder: any Encoder) throws {
    switch self {
    case .profile(let profile): try profile.encode(to: encoder)
    case .profiles(let profiles): try profiles.encode(to: encoder)
    }
  }
}

/// The answer of `remove profile`: the payload of `removeProfile`.
struct ModelsToolRemoval: Encodable, Sendable {
  let id: String
  let layer: String
  let profile: ModelsToolProfile?

  /// The answer of a payload of the endpoint.
  ///
  /// - Parameter payload: The payload.
  init(_ payload: ModelsGraphRemoveProfilePayload) {
    id = payload.id.text
    layer = payload.layer.toolText
    profile = payload.profile.map(ModelsToolProfile.init)
  }
}

/// One page of a list in an answer of ``ModelsTool``: the items and the cursor of the next page,
/// the same two fields as a page of the endpoint.
struct ModelsToolPage<Item: Encodable & Sendable>: Encodable, Sendable {
  /// The items of the page, in the order of the list.
  let items: [Item]

  /// The cursor of the next page, for the `cursor` parameter, or `nil` on the last page.
  let nextCursor: String?

  /// Makes the page of a page of the list, with each item in its tool form.
  ///
  /// - Parameters:
  ///   - page: The page of the list.
  ///   - transform: Gives the tool form of one item.
  init<Source: Sendable>(_ page: Page<Source>, _ transform: (Source) -> Item) {
    items = page.items.map(transform)
    nextCursor = page.nextCursor
  }
}

/// One finding in an answer of ``ModelsTool``: the fields of the type
/// `Diagnostic` of the endpoint.
struct ModelsToolDiagnostic: Encodable, Sendable {
  let code: String
  let severity: CatalogDiagnostic.Severity
  let id: String?
  let path: String?
  let message: String

  /// The answer of a finding.
  ///
  /// - Parameter diagnostic: The finding.
  init(_ diagnostic: CatalogDiagnostic) {
    code = diagnostic.code
    severity = diagnostic.severity
    id = diagnostic.id?.text
    path = diagnostic.path
    message = diagnostic.message
  }
}

extension ModelsGraphProfileModel: Encodable {
  /// The keys beside the fields of the model.
  private enum CodingKeys: CodingKey {
    case slot
    case reasoningEffort
  }

  /// Writes the fields of the model and the other fields in one object, as the
  /// `ProfileModel` type of the endpoint has them.
  ///
  /// - Parameter encoder: The encoder.
  /// - Throws: The error of the encoder.
  func encode(to encoder: any Encoder) throws {
    try model.encode(to: encoder)
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(slot, forKey: .slot)
    try container.encodeIfPresent(reasoningEffort, forKey: .reasoningEffort)
  }
}

extension ModelsGraphSlotModel: Encodable {
  /// The keys beside the fields of ``ModelsGraphProfileModel``.
  private enum CodingKeys: CodingKey {
    case candidates
    case active
    case restartRequired
  }

  /// Writes the fields of the model and the other fields in one object, as the
  /// `SlotModel` type of the endpoint has them.
  ///
  /// - Parameter encoder: The encoder.
  /// - Throws: The error of the encoder.
  func encode(to encoder: any Encoder) throws {
    try ModelsGraphProfileModel(slot: slot, model: model, reasoningEffort: reasoningEffort)
      .encode(to: encoder)
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(candidates, forKey: .candidates)
    try container.encodeIfPresent(active, forKey: .active)
    try container.encode(restartRequired, forKey: .restartRequired)
  }
}

import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRouter
import GraphQL
import Graphiti

// The GraphQL types of the `models` endpoint (ModelsGraph).

/// The `ModelSlot` enum of the schema.
enum ModelsGraphSlot: String, Codable, CaseIterable, Sendable {
  /// The slot of the main work.
  case standard = "STANDARD"

  /// The slot of the fast model.
  case flash = "FLASH"

  /// The slot of the embedding model.
  case embedding = "EMBEDDING"

  /// The slot of the decision model.
  case decision = "DECISION"

  /// The schema value of a slot.
  ///
  /// - Parameter slot: The slot.
  init(_ slot: ModelSlot) {
    switch slot {
    case .standard: self = .standard
    case .flash: self = .flash
    case .embedding: self = .embedding
    case .decision: self = .decision
    }
  }

  /// The slot of this schema value.
  var slot: ModelSlot {
    switch self {
    case .standard: .standard
    case .flash: .flash
    case .embedding: .embedding
    case .decision: .decision
    }
  }
}

/// The `ModelDiskState` enum of the schema.
enum ModelsGraphDiskState: String, Codable, CaseIterable, Sendable {
  /// Each file is on disk.
  case complete = "COMPLETE"

  /// Some bytes are on disk.
  case partial = "PARTIAL"

  /// No byte is on disk.
  case missing = "MISSING"

  /// The schema value of a state.
  ///
  /// - Parameter state: The state.
  init(_ state: ModelDiskState) {
    switch state {
    case .complete: self = .complete
    case .partial: self = .partial
    case .missing: self = .missing
    }
  }
}

/// The `ProfileFit` enum of the schema.
enum ModelsGraphProfileFit: String, Codable, CaseIterable, Sendable {
  /// The profile fits the memory budget of the machine.
  case fits = "FITS"

  /// The profile does not fit the memory budget of the machine.
  case doesNotFit = "DOES_NOT_FIT"

  /// The fit is not known: the endpoint has no fit estimate.
  case unknown = "UNKNOWN"

  /// The schema value of a report.
  ///
  /// - Parameter report: The report, or `nil` when the endpoint has no fit
  ///   estimate.
  init(_ report: ProfileFitReport?) {
    guard let report else {
      self = .unknown
      return
    }
    self = report.fits ? .fits : .doesNotFit
  }
}

/// The `ModelChangeReason` enum of the schema.
enum ModelsGraphChangeReason: String, Codable, CaseIterable, Sendable {
  /// The value of `profile` in the settings changed.
  case profile = "PROFILE"

  /// The files of a model on disk changed, for example a download ended.
  case disk = "DISK"
}

/// The `ProfileLayerName` enum of the schema: the kind of the layer of a
/// profile file.
enum ModelsGraphProfileLayerName: String, Codable, CaseIterable, Sendable {
  /// The project layer of a working directory.
  case project = "PROJECT"

  /// The user layer.
  case user = "USER"

  /// The marketplace layer: the default profiles of the marketplace,
  /// which are read-only.
  case marketplace = "MARKETPLACE"

  /// The schema value of a layer.
  ///
  /// - Parameter layer: The layer.
  init(_ layer: ProfileLayer) {
    switch layer {
    case .project: self = .project
    case .user: self = .user
    case .marketplace: self = .marketplace
    }
  }

  /// The settings level of a change of this layer.
  ///
  /// - Parameter cwd: The working directory of the project layer, or `nil`.
  /// - Returns: The level.
  /// - Throws: ``ModelsGraphError/readOnlyLayer`` for the marketplace layer, and
  ///   ``ModelsGraphError/missingWorkingDirectory`` for the project layer
  ///   with no working directory.
  func level(cwd: URL?) throws -> SettingsLevel {
    switch self {
    case .user:
      return .user
    case .marketplace:
      throw ModelsGraphError.readOnlyLayer
    case .project:
      guard let cwd else { throw ModelsGraphError.missingWorkingDirectory }
      return .session(cwd)
    }
  }
}

/// The `ProfileLayer` object: the layer of the file of a profile.
struct ModelsGraphProfileLayer: Sendable {
  /// The kind of the layer.
  let name: ModelsGraphProfileLayerName

  /// The absolute path of the folder that holds the `profiles` folder of the
  /// layer, or `nil` for a layer with no folder. Each layer of today has one.
  let root: String?

  /// The layer of an entry.
  ///
  /// - Parameter entry: The entry of the profile file.
  init(_ entry: ProfileEntry) {
    name = ModelsGraphProfileLayerName(entry.layer)
    let profilesFolder = URL(fileURLWithPath: entry.path).deletingLastPathComponent()
    root = profilesFolder.deletingLastPathComponent().path
  }
}

/// The `ModelChangeApplies` enum of the schema: when a change takes effect.
enum ModelsGraphChangeApplies: String, Codable, CaseIterable, Sendable {
  /// At the next launch of the agent: the agent resolves its profile one
  /// time, when it starts. Each session of the running agent keeps the
  /// models of that launch.
  case nextLaunch = "NEXT_LAUNCH"

  /// Now: the change is a fact of the disk.
  case now = "NOW"
}

/// The fields of one model and its drafter that a row and a choice share.
struct ModelsGraphModelFields: Encodable, Sendable {
  /// The repository, or the location of a local model.
  let repo: String

  /// The path inside the repository, or null.
  let path: String?

  /// The pinned revision, or null.
  let revision: String?

  /// The GGUF file of the model, or null for a model that is not GGUF.
  let file: String?

  /// The MTP drafter in the text form of a reference, or null.
  let drafter: String?

  /// The download size of the model and its drafter in bytes, or null.
  let sizeBytes: Double?

  /// The bytes of the model and its drafter on disk.
  let presentBytes: Double

  /// The disk state of the model and its drafter.
  let state: ModelsGraphDiskState

  /// The error of a storage read, or null.
  let storageError: String?

  /// The fields of a report.
  ///
  /// - Parameter report: The storage report of the model.
  init(_ report: ModelsReport) {
    repo = report.ref.repo
    path = report.ref.path
    revision = report.ref.revision
    file = report.file
    drafter = report.ref.drafter?.stringValue
    sizeBytes = report.sizeBytes.map(Double.init)
    presentBytes = Double(report.presentBytes)
    state = ModelsGraphDiskState(report.state)
    storageError = report.storageError
  }
}

/// The `ModelReasoningEffort` object: the reasoning effort levels of one model
/// (D218), which the probe of its chat template found at its first load on
/// this machine (``ReasoningEffortLevelsRecord``).
struct ModelsGraphReasoningEffort: Encodable, Sendable {
  /// The levels of the model, in the order of the probe, with the names of
  /// the model. Empty for a model with no levels.
  let levels: [String]

  /// The level that the model uses with no `reasoning_effort`, or `nil`
  /// for a model with no levels.
  let defaultLevel: String?

  /// True when the model can turn its reasoning off.
  let hasOff: Bool

  /// The values that a session on the model and the
  /// `profiles.<name>.effort` setting take: each level of the model. Empty
  /// for a model with no levels.
  let sessionLevels: [String]

  /// The object of the levels of a model.
  ///
  /// - Parameter levels: The levels of the model.
  init(_ levels: ReasoningEffortLevels) {
    self.levels = levels.levels
    defaultLevel = levels.defaultLevel
    hasOff = levels.hasOff
    sessionLevels = levels.sessionLevelNames
  }

  /// The object of the levels of a model in a record of the levels.
  ///
  /// - Parameters:
  ///   - ref: The model.
  ///   - recorded: The levels of each recorded model, by the text form of
  ///     its reference.
  /// - Returns: The object, or `nil` when no load on this machine probed
  ///   the model.
  static func of(_ ref: ModelRef, in recorded: [String: ReasoningEffortLevels]) -> Self? {
    recorded[ref.stringValue].map(Self.init)
  }
}

/// The `SlotModel` object: the selected model of one slot.
struct ModelsGraphSlotModel: Sendable {
  /// The slot.
  let slot: ModelsGraphSlot

  /// The fields of the first candidate of the slot.
  let model: ModelsGraphModelFields

  /// Each candidate of the slot in the settings, in order.
  let candidates: [Map]

  /// The model that runs in the slot now, or null when no agent runs.
  let active: String?

  /// True when the settings differ from the launch of the running agent.
  let restartRequired: Bool

  /// The reasoning effort levels of the first candidate, or `nil` when no
  /// load on this machine probed it.
  let reasoningEffort: ModelsGraphReasoningEffort?

  var repo: String { model.repo }
  var path: String? { model.path }
  var revision: String? { model.revision }
  var file: String? { model.file }
  var drafter: String? { model.drafter }
  var sizeBytes: Double? { model.sizeBytes }
  var presentBytes: Double { model.presentBytes }
  var state: ModelsGraphDiskState { model.state }
  var storageError: String? { model.storageError }
}

/// The `ProfileModel` object: the model of one slot of a profile.
struct ModelsGraphProfileModel: Sendable {
  /// The slot.
  let slot: ModelsGraphSlot

  /// The fields of the first candidate of the slot in the profile.
  let model: ModelsGraphModelFields

  /// The reasoning effort levels of the first candidate, or `nil` when no
  /// load on this machine probed it.
  let reasoningEffort: ModelsGraphReasoningEffort?

  var repo: String { model.repo }
  var path: String? { model.path }
  var revision: String? { model.revision }
  var file: String? { model.file }
  var drafter: String? { model.drafter }
  var sizeBytes: Double? { model.sizeBytes }
  var presentBytes: Double { model.presentBytes }
  var state: ModelsGraphDiskState { model.state }
  var storageError: String? { model.storageError }
}

/// The `ModelProfile` object: one profile that the user can select.
struct ModelsGraphProfile: Sendable {
  /// The name of the profile: the value of `profile`.
  let name: String

  /// The layer of the file of the profile.
  let layer: ModelsGraphProfileLayer

  /// The id of the marketplace that gives the profile, or `nil` for a profile
  /// file of the user or the project.
  let marketplaceId: ToolkitID?

  /// The path of the file of the profile.
  let path: String

  /// The description of the profile.
  let description: String

  /// True when `profile` at the user level names this profile.
  let selected: Bool

  /// True when the running agent launched with this profile.
  let active: Bool

  /// True when this profile is selected and the running agent launched
  /// with a different profile.
  let restartRequired: Bool

  /// The model of each slot.
  let models: [ModelsGraphProfileModel]

  /// The download size of the different models and drafters of the
  /// profile, each counted one time, or `nil` when a size is not known.
  let downloadBytes: Double?

  /// The bytes of the different models and drafters on disk.
  let presentBytes: Double

  /// The disk state of the profile.
  let state: ModelsGraphDiskState

  /// The fit of the profile against the memory budget of the machine.
  let fit: ModelsGraphProfileFit

  /// The bytes that the profile needs, also when it does not fit (then more
  /// than ``budgetBytes``), or `nil` when the estimate cannot compute them
  /// or no estimate ran; ``unknownNeedReason`` then tells why.
  let requiredBytes: Double?

  /// The code of the reason why the estimate cannot compute
  /// ``requiredBytes`` (``ProfileFitReport/UnknownNeedReason/code``), or
  /// `nil` when the bytes are known or no estimate ran.
  let unknownNeedReason: String?

  /// The memory budget of the machine, or `nil` when no estimate ran.
  let budgetBytes: Double?

  /// The readable reason of a fit that failed, or `nil`.
  let fitError: String?

  /// The context window of ``requiredBytes``, in tokens, or `nil` when the
  /// bytes are not known or no estimate ran.
  let contextTokens: Int?

  /// The place of the profile in the default list of the marketplace, 0 for
  /// the first, or `nil` when the profile is not a default profile. The list
  /// goes from the largest profile to the smallest.
  let defaultOrder: Int?

  /// The reasoning effort levels of the `standard` model of the profile,
  /// which the `profiles.<name>.effort` setting takes, or `nil` when no
  /// load on this machine probed that model.
  let reasoningEffort: ModelsGraphReasoningEffort?

  /// The working directory of the project layer of the read, or `nil`. The
  /// findings of the profile are of this directory.
  let cwd: URL?

  /// The id of the profile: its name.
  var id: ToolkitID { ToolkitID(name) }

  /// `ModelProfile.content`: the full text of the file that ``path`` names.
  ///
  /// - Returns: The text.
  /// - Throws: The error of ``readContent()``.
  func content(context _: ModelsGraphContext, arguments _: NoArguments) async throws -> String {
    try await readContent()
  }

  /// Reads the full text of the file that ``path`` names.
  ///
  /// The row does not hold the text. This function reads the file, thus a
  /// query that does not select `content` makes no such read.
  ///
  /// - Returns: The text.
  /// - Throws: ``ModelsGraphError/invalidProfile(detail:)`` when the file
  ///   cannot be read, for example because it went after the row was made.
  func readContent() async throws -> String {
    try await ModelsGraphError.withCodedErrors {
      try ProfileLayers.text(of: URL(fileURLWithPath: path))
    }
  }
}

/// The `ProfileNote` object: one profile file that this agent cannot load,
/// because its `requires` is higher than the version of the agent (D226).
struct ModelsGraphProfileNote: Sendable, Equatable {
  /// The name of the profile.
  let name: String

  /// The layer of the file.
  let layer: ModelsGraphProfileLayerName

  /// The path of the file.
  let path: String

  /// The `requires` value of the file: the lowest version of the agent
  /// that can load the profile.
  let requires: String

  /// The version of this agent.
  let agentVersion: String

  /// The text of the note, for a person.
  var text: String {
    "The profile \"\(name)\" needs agent version \(requires) or higher, and this agent is version "
      + "\(agentVersion). The list does not show it. Update the agent to use it."
  }
}

/// The arguments of `Query.profiles`, `Query.profileNotes` and
/// `Query.diagnostics`.
struct ModelsGraphProfilesArguments: Codable, Sendable {
  /// The absolute path of the working directory whose project layer the
  /// list reads, or `nil` for the user layer and the marketplace layer.
  let cwd: String?

  /// The size of a page of `profiles` and `diagnostics`, or `nil` for the default size
  /// (`ListPaging.defaultSize`).
  var first: Int?

  /// The cursor of a page of `profiles` and `diagnostics`, or `nil` for the first page.
  var after: String?

  /// The filter of `profiles` in the one query syntax of the search, or `nil`
  /// for each profile (``ModelsGraphProfileMetadata``).
  var filter: String?

  /// The page request of `first` and `after`.
  ///
  /// - Returns: The request.
  /// - Throws: `PageError` for a size or a cursor that does not read.
  func pageRequest() throws -> PageRequest {
    try PageArguments(first: first, after: after).request()
  }
}

/// The arguments of `Query.models`.
struct ModelsGraphModelsArguments: Codable, Sendable {
  /// The size of a page, or `nil` for the default size (`ListPaging.defaultSize`).
  var first: Int?

  /// The cursor of a page, or `nil` for the first page.
  var after: String?

  /// The page request of `first` and `after`.
  ///
  /// - Returns: The request.
  /// - Throws: `PageError` for a size or a cursor that does not read.
  func pageRequest() throws -> PageRequest {
    try PageArguments(first: first, after: after).request()
  }
}

/// The arguments of `Query.profile`.
struct ModelsGraphProfileArguments: Codable, Sendable {
  /// The id of the profile: the name of its file.
  let id: ToolkitID

  /// The absolute path of the working directory whose project layer
  /// applies, or `nil` for the user layer and the marketplace layer.
  let cwd: String?
}

/// The arguments of `Mutation.saveProfile`.
struct ModelsGraphSaveProfileArguments: Codable, Sendable {
  /// The name of the profile: the name of its file.
  let name: String

  /// The keys of the profile file. Each key is optional.
  let profile: Map

  /// The layer of the file.
  let layer: ModelsGraphProfileLayerName

  /// The working directory of the project layer, or `nil`.
  let cwd: String?
}

/// The arguments of `Subscription.changes`.
struct ModelsGraphChangesArguments: Codable, Sendable {
  /// The cursor to resume after, or null for the changes from now.
  let after: String?
}

extension ModelRef {
  /// This reference in its `config.yaml` encoding, as a GraphQL `JSON`
  /// value: a string, or a mapping when the reference has a drafter.
  var graphQLMap: Map {
    guard let data = try? JSONEncoder().encode(self),
      let map = try? Map.decodingJSON(data)
    else {
      return .string(stringValue)
    }
    // The decode does not sort the keys of a mapping, and this does.
    return YAMLValue(graphQLMap: map).graphQLMap
  }
}

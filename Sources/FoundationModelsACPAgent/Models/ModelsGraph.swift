import Foundation
import FoundationModelsExtras
import FoundationModelsRouter
import GraphQL
import Graphiti

/// The `models` GraphQL endpoint (D183 (c), D100 (d), ACPA-21, D189): the
/// profiles that the user can select, the model of each slot of the
/// selected profile, and the download size, the disk state and the fit of
/// each of them, for the Models pane of the settings.
///
/// - `Query.profiles(cwd:)` gives one row for each profile file that reads:
///   the project layer of `cwd`, the user layer, then the marketplace
///   layer (the default profiles of the marketplace, D226), the first layer
///   of a name winning (``ProfileLayers``). A file whose `requires` is
///   higher than the version of the agent is not a row:
///   `Query.diagnostics(cwd:)` gives a finding for it, as for each file that
///   does not load, and the older `Query.profileNotes(cwd:)` gives one note
///   with its name for it only. A row shows the
///   name, the layer, the description, if the profile is selected and if it
///   is active, the model of each slot, the download size and the bytes on
///   disk of its different models (each counted one time), its disk state,
///   and its fit against the memory budget of the machine.
/// - `Query.profile(id:cwd:)` gives one such row, or `null`.
/// - `Mutation.addProfile(input:)`, `Mutation.updateProfile(input:)` and
///   `Mutation.removeProfile(input:)` change a profile file of the user layer
///   or of a project layer through the profile store (D251). The older
///   `Mutation.saveProfile(name:profile:layer:cwd:)`, which adds or replaces,
///   stays as its own field, and writes through the same code. A child agent
///   run cannot call a mutation (D193).
/// - `Query.models` gives one row for each slot of the selected profile:
///   `STANDARD`, `FLASH`, `EMBEDDING` and `DECISION`. It is read-only.
/// - Each model of a row, and each profile (its `standard` model), gives
///   its reasoning effort levels (D218): the levels, the default level, the
///   Off flag, and the values of a session level. The levels come from the
///   record of the loads on this machine (``ReasoningEffortLevelsRecord``),
///   thus a model gives them after its first load, and `null` before it.
/// - `Subscription.changes(after:)` gives a change when `profile`
///   changes at the user level or a profile file changes (`reason: PROFILE`,
///   `appliesAt: NEXT_LAUNCH`), or when the disk state of a model of a profile changes
///   (`reason: DISK`, `appliesAt: NOW`). `Query.cursor` gives the cursor of
///   the newest change.
///
/// A profile change applies at the next launch of the agent: the agent
/// resolves its profile one time, when it starts, and each session of the
/// running agent keeps the models of that launch.
///
/// The endpoint writes no setting. A client selects a profile through the
/// `settings` endpoint: `updateSetting(input: {id: "profile",
/// value: "<name>", level: USER})`.
///
/// No read of the endpoint downloads a model or loads a model. The agent
/// makes one endpoint over its settings store (``RoutedACPAgent/modelsEndpoint``).
/// A host that needs the endpoint before the agent exists, for example before
/// the first download, makes one with
/// ``init(store:storage:profiles:launched:active:fitEstimator:effortLevels:diskPollInterval:)``.
public final class ModelsGraph: GraphQLEndpoint, Sendable {
  /// The name of the endpoint.
  public static let endpointName = "models"

  /// The default time between two reads of the disk while a subscriber is
  /// open.
  public static let defaultDiskPollInterval: Duration = .seconds(30)

  /// The name of the endpoint.
  public let name = endpointName

  /// The version of the schema. In version 2, `ModelProfile.layer` is the
  /// object `ProfileLayer { name root }`: the old selection `{ layer }`
  /// becomes `{ layer { name } }`. In version 1 it was an enum value. Version
  /// 2 also has the error codes of the catalog contract: `READ_ONLY`,
  /// `INVALID_NAME` and `NO_PROFILE_FILE` of version 1 are gone. Version 2
  /// has no `deleteProfile`: `removeProfile` does its work. In version 1 it
  /// was a field with the arguments `name`, `layer` and `cwd`, and it gave
  /// `true`.
  public static let schemaVersion = "2"

  /// The version of the schema: ``schemaVersion``.
  public let version = schemaVersion

  /// The scope of each `models` endpoint: the server.
  public static let endpointScope = GraphQLEndpointScope.server

  /// The scope of the endpoint: ``endpointScope``.
  public let scope = endpointScope

  /// The reads and the changes of the endpoint. The `models` tool
  /// (``ModelsTool``) uses the same engine.
  let engine: ModelsEngine

  /// The change feed.
  private let feed: ModelsGraphChangeFeed

  /// Tells if a call runs in a child agent run, for the gate of each call (``KnownCallerGate``).
  private let isChildRun: @Sendable () -> Bool

  /// Stops the watches of the endpoint: the watch of the `profiles` folder of the user level, and
  /// the tasks of the change feed. The call returns after each watch of a folder stopped. The
  /// shutdown of the agent calls it, because the process has one folder watcher, and a watch
  /// that stays is on it for the life of the process.
  func stopWatching() async {
    await feed.stop(profiles: engine.profileStore)
  }

  /// Makes the endpoint.
  ///
  /// - Parameters:
  ///   - store: The settings store. The endpoint reads the user level.
  ///   - storage: The reader of the model storage. Give the cache folder and
  ///     the token provider of the model loads.
  ///   - profiles: The profile store, or `nil` (the default) for a store
  ///     over the settings folders of `store`.
  ///   - launched: The profile section that the running agent resolved at its
  ///     launch, or `nil` (the default) when no agent runs yet.
  ///   - active: The model that runs in each slot, or none (the default).
  ///   - fitEstimator: The source of the fit estimate of each profile, or
  ///     `nil` (the default) when the fit is not known: then each profile
  ///     has the fit `UNKNOWN`. A host gives the estimate of its router
  ///     also before the agent exists.
  ///   - effortLevels: The record of the reasoning effort levels of each
  ///     model that a load on this machine probed (D218), or `nil` (the
  ///     default) when the endpoint gives no levels. A host gives the
  ///     record of its home (``AgentHome/reasoningEffortLevelsFile``) also
  ///     before the agent exists.
  ///   - diskPollInterval: The time between two reads of the disk while a
  ///     subscriber is open.
  public convenience init(
    store: SettingsStore, storage: any ModelStorageSource, profiles: ProfileStore? = nil,
    launched: ProfileConfiguration? = nil, active: [ModelSlot: ModelRef] = [:],
    fitEstimator: (any ProfileFitEstimating)? = nil,
    effortLevels: ReasoningEffortLevelsRecord? = nil,
    diskPollInterval: Duration = ModelsGraph.defaultDiskPollInterval
  ) {
    self.init(
      store: store, storage: storage, profiles: profiles, launched: launched, active: active,
      fitEstimator: fitEstimator, effortLevels: effortLevels, diskPollInterval: diskPollInterval,
      isChildRun: ChildAgentRun.isCurrent)
  }

  /// Makes the endpoint with a given test of a child agent run.
  ///
  /// - Parameters:
  ///   - store: The settings store.
  ///   - storage: The reader of the model storage.
  ///   - profiles: The profile store, or `nil` for a store over the
  ///     settings folders of `store`.
  ///   - launched: The profile section of the launch, or `nil`.
  ///   - active: The model that runs in each slot.
  ///   - fitEstimator: The source of the fit estimate, or `nil`.
  ///   - effortLevels: The record of the reasoning effort levels, or `nil`.
  ///   - diskPollInterval: The time between two reads of the disk.
  ///   - isChildRun: Tells if a call runs in a child agent run. A test gives
  ///     its own answer.
  init(
    store: SettingsStore, storage: any ModelStorageSource, profiles: ProfileStore? = nil,
    launched: ProfileConfiguration? = nil, active: [ModelSlot: ModelRef] = [:],
    fitEstimator: (any ProfileFitEstimating)? = nil,
    effortLevels: ReasoningEffortLevelsRecord? = nil,
    diskPollInterval: Duration = ModelsGraph.defaultDiskPollInterval,
    isChildRun: @escaping @Sendable () -> Bool
  ) {
    self.isChildRun = isChildRun
    engine = ModelsEngine(
      store: store,
      profileStore: profiles
        ?? ProfileStore(settingsFolders: store.settingsFolders, watchService: store.watchService),
      isChildRun: isChildRun, storage: storage, launched: launched, active: active,
      fitEstimator: fitEstimator, effortLevels: effortLevels)
    feed = ModelsGraphChangeFeed(engine: engine, diskPollInterval: diskPollInterval)
  }

  /// The schema of the endpoint in SDL.
  public var schema: String {
    switch ModelsGraphAPI.builtSchema {
    case .success(let built): printSchema(schema: built.schema)
    case .failure: ""
    }
  }

  /// The built schema that runs the documents, so that a gate that is built from the endpoint
  /// (the composed endpoint, the tunnel) reads the arguments that a resolver gets. `nil` when the
  /// schema did not build: then a gate has the SDL, which is empty, and refuses each call.
  public var executableSchema: GraphQLSchema? {
    (try? ModelsGraphAPI.builtSchema.get())?.schema
  }

  /// The name hints of the correction of a wrong name on this endpoint (`GraphQLNameHints` of
  /// Extras): the real name of each old name that the endpoint rewrote before GraphQL was strict
  /// (Extras "GraphQL is strict"). An old name still fails validation; the correction names the
  /// field, the argument or the `input` field to use. The group `profiles` has its own names, so
  /// it has its own hints (``groupNameHints``). The table is built one time for all `models`
  /// endpoints, as `ModelsGraphAPI.builtSchema` is.
  public static let endpointNameHints = nameHintsOrNone()

  /// The name hints of the endpoint: ``endpointNameHints``.
  public let nameHints = ModelsGraph.endpointNameHints

  /// Builds the table of ``endpointNameHints``, or gives no hint when the build fails. A hint only adds
  /// text to a correction, so the endpoint stays usable without it.
  /// `ModelsGraphProfileCatalogTests.theNameHintsBuild` proves that the build does not fail.
  ///
  /// - Returns: The table, or an empty table.
  private static func nameHintsOrNone() -> [String: String] {
    do {
      return try oldNameHints()
    } catch {
      assertionFailure("the name hints of the models endpoint did not build: \(error)")
      ACPAgentTelemetry.logger(.graphQLTunnel).error(
        "The name hints of the models endpoint did not build. A correction has no hint.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      return [:]
    }
  }

  /// Builds the name hints: only the old names that the nearest-name search of Extras does not
  /// correct (`ModelsGraphProfileCatalogTests.anOldNameGetsTheCorrection` and
  /// `anOldSubscriptionNameGetsTheCorrection` are red with no hint for each one).
  ///
  /// - Returns: The real name of each old name, by the key of the old name.
  /// - Throws: An error of the schema builder, or a `GraphQLNameHintError` for a hint that does
  ///   not agree with the schema.
  static func oldNameHints() throws -> [String: String] {
    let profileInputs = ["AddProfileInput", "UpdateProfileInput", "RemoveProfileInput"]
    var hints = try GraphQLNameHints(
      schema: printSchema(schema: try ModelsGraphAPI.builtSchema.get().schema))
    try hints.hint(["slots"], to: "models", at: ["Query"])
    try hints.hint(["presets"], to: "profiles", at: ["Query"])
    try hints.hint(["createProfile"], to: "addProfile", at: ["Mutation"])
    try hints.hint(["since"], to: "after", at: ["Subscription.changes"])
    try hints.hint(["name", "profileName"], to: "id", at: ["Query.profile"] + profileInputs)
    try hints.hint(["text"], to: "content", at: ["AddProfileInput", "UpdateProfileInput"])
    try hints.hint(["source", "target"], to: "layer", at: profileInputs)
    return hints.table
  }

  /// The schema of the endpoint for `GraphQLGate`: the one built schema of each `models` endpoint,
  /// or, when that schema did not build, a gate schema of this endpoint, which refuses each call
  /// with `GATE_CANNOT_CHECK`.
  private var gateSchema: GraphQLGateSchema {
    ModelsGraphAPI.gateSchema ?? GraphQLGateSchema(endpoint: self)
  }

  /// Runs one GraphQL document.
  ///
  /// - Parameters:
  ///   - query: The GraphQL document.
  ///   - variables: The values of the variables of the document.
  ///   - operationName: The operation of the document to run, or `nil`.
  ///   - viewer: The client that makes the call: a person gives a viewer, and
  ///     a model run gives `nil` and calls inside its `ToolContext`. A
  ///     mutation with neither gets `UNKNOWN_CALLER` (``KnownCallerGate``).
  ///     Each client sees the same models. A client with the trust
  ///     `external` cannot change a profile.
  /// - Returns: The GraphQL response as JSON text.
  /// - Throws: A fault that is not a GraphQL error.
  public func execute(
    query: String, variables: [String: Map], operationName: String?, viewer: GraphQLViewer?
  ) async throws -> String {
    if let denial = try await KnownCallerGate.denial(
      of: query, variables: variables, operationName: operationName, on: self,
      schema: gateSchema, viewer: viewer, isChildRun: isChildRun())
    {
      return denial
    }
    return try await ModelsGraphAPI(schema: try ModelsGraphAPI.builtSchema.get()).respond(
      to: query, variables: variables, operationName: operationName, nameHints: nameHints,
      formattedWith: .sortedKeys, context: context(of: viewer))
  }

  /// Starts one GraphQL subscription.
  ///
  /// - Parameters:
  ///   - query: The subscription document.
  ///   - variables: The values of the variables of the document.
  ///   - operationName: The operation of the document to run, or `nil`.
  ///   - viewer: The client that makes the call, or `nil` for the agent.
  /// - Returns: The GraphQL response of each event as JSON text.
  /// - Throws: A fault that is not a GraphQL error.
  public func subscribe(
    query: String, variables: [String: Map], operationName: String?, viewer: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    try await ModelsGraphAPI(schema: try ModelsGraphAPI.builtSchema.get()).subscribe(
      to: query, variables: variables, operationName: operationName, nameHints: nameHints,
      formattedWith: .sortedKeys, context: context(of: viewer))
  }

  /// The context of one call.
  ///
  /// - Parameter viewer: The client that makes the call, or `nil` for the
  ///   agent.
  /// - Returns: The context.
  private func context(of viewer: GraphQLViewer?) -> ModelsGraphContext {
    ModelsGraphContext(engine: engine, feed: feed, viewer: viewer)
  }
}

// MARK: - Context and resolver

/// The context of one call of the `models` endpoint.
struct ModelsGraphContext: GraphQLRunContext {
  /// The warnings of the call.
  let warnings = ResponseWarnings()

  /// The reads of the endpoint.
  let engine: ModelsEngine

  /// The change feed of the endpoint.
  let feed: ModelsGraphChangeFeed

  /// The client that makes the call, or `nil` for the agent.
  let viewer: GraphQLViewer?
}

/// The root resolver of the `models` endpoint.
struct ModelsGraphResolver: Sendable {
  /// `Query.models`.
  func models(context: ModelsGraphContext, arguments _: NoArguments) async throws
    -> [ModelsGraphSlotModel]
  {
    try await context.engine.slotModels()
  }

  /// `Query.profiles`.
  func profiles(context: ModelsGraphContext, arguments: ModelsGraphProfilesArguments) async throws
    -> Page<ModelsGraphProfile>
  {
    // One row for each name: the first layer of a name wins, so the id is unique in the list.
    let cwd = try Self.workingDirectory(arguments.cwd)
    return try ModelsGraphProfileMetadata.page(
      of: try await context.engine.profiles(cwd: cwd), filter: arguments.filter,
      request: arguments.pageRequest(), cwd: cwd
    ).map(\.profile)
  }

  /// `Query.profile`.
  func profile(context: ModelsGraphContext, arguments: ModelsGraphProfileArguments) async throws
    -> ModelsGraphProfile?
  {
    try await context.engine.profile(
      named: arguments.id.text, cwd: Self.workingDirectory(arguments.cwd))
  }

  /// `Query.profileNotes`.
  func profileNotes(context: ModelsGraphContext, arguments: ModelsGraphProfilesArguments) throws
    -> [ModelsGraphProfileNote]
  {
    context.engine.profileNotes(cwd: try Self.workingDirectory(arguments.cwd))
  }

  /// `Mutation.saveProfile`.
  func saveProfile(context: ModelsGraphContext, arguments: ModelsGraphSaveProfileArguments)
    async throws -> ModelsGraphProfile
  {
    try await context.engine.saveProfile(
      name: arguments.name, keys: YAMLValue(graphQLMap: arguments.profile), layer: arguments.layer,
      cwd: Self.workingDirectory(arguments.cwd))
  }

  /// The URL of the working directory of a call.
  ///
  /// - Parameter path: The path that the call gave, or `nil`.
  /// - Returns: The directory URL, or `nil` when the call gave none.
  /// - Throws: ``ModelsGraphError/relativeWorkingDirectory(path:)`` for a
  ///   path that is not absolute.
  static func workingDirectory(_ path: String?) throws -> URL? {
    guard let path else { return nil }
    guard SessionSetup.isAbsolute(path) else {
      throw ModelsGraphError.relativeWorkingDirectory(path: path)
    }
    return URL(fileURLWithPath: path, isDirectory: true)
  }

  /// `Query.cursor`.
  func cursor(context: ModelsGraphContext, arguments _: NoArguments) async throws -> String {
    try await context.feed.log.cursor(for: .trusted)
  }

  /// `Subscription.changes(after:)`. The subscription counts as a
  /// subscriber of the disk watch while it is open.
  func changes(context: ModelsGraphContext, arguments: ModelsGraphChangesArguments) async
    -> ModelsGraphChangeLog.Changes
  {
    let feed = context.feed
    _ = await feed.settingsWatch.value
    _ = await feed.profileWatch.value
    await feed.watch.subscribe()
    let inner = await feed.log.changes(after: arguments.after, for: .trusted)
    return AsyncThrowingStream { continuation in
      let task = Task {
        do {
          for try await entry in inner {
            continuation.yield(entry)
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in
        task.cancel()
        Task { await feed.watch.unsubscribe() }
      }
    }
  }
}

// MARK: - The API

/// The Graphiti API of the `models` endpoint.
struct ModelsGraphAPI: API {
  /// The schema, built one time.
  static let builtSchema = Result { try makeSchema() }

  /// The schema of each `models` endpoint for `GraphQLGate`, built one time from ``builtSchema``,
  /// or `nil` when the schema did not build.
  static let gateSchema = (try? builtSchema.get()).map { GraphQLGateSchema(schema: $0.schema) }

  /// The root resolver.
  let resolver = ModelsGraphResolver()

  /// The schema.
  let schema: Schema<ModelsGraphResolver, ModelsGraphContext>

  /// A type of the schema.
  typealias SchemaType = TypeComponent<ModelsGraphResolver, ModelsGraphContext>

  /// The text of the description of a `cwd` argument.
  static let cwdDescription =
    "The absolute path of the working directory whose PROJECT layer applies, or null for none."

  /// The text of the description of a profile change.
  static let appliesText =
    "A profile change applies at the next launch of the agent: the agent resolves its profile when it starts, "
    + "and each session of the running agent keeps the models of that launch."

  /// The text that tells which default a key of a profile file takes when
  /// the file leaves it out. The `saveProfile` argument, the
  /// `AddProfileInput` object and the `models` tool use this one text.
  static let profileDefaultsText =
    "The standard key is required, because the agent has no default standard model. Each other "
    + "key is optional; a key left out takes the default of Router's profile definition "
    + "(flash: the standard list; kvBits: none, an unquantized KV cache)."

  /// Builds the schema.
  private static func makeSchema() throws -> Schema<ModelsGraphResolver, ModelsGraphContext> {
    try SchemaBuilder(ModelsGraphResolver.self, ModelsGraphContext.self)
      .addToolkitScalars()
      .addToolkitIDScalar()
      // Adds the shared types. The later field of diagnosticsField() replaces
      // the root field, because Graphiti keeps the last field of a name.
      .addDiagnostics { _ in { context, _ in context.engine.diagnostics(cwd: nil) } }
      .add {
        GraphQLPage.objectType(of: ModelsGraphProfile.self, itemType: "ModelProfile")
        Enum(ModelsGraphSlot.self, as: "ModelSlot") {
          Value(.standard).description("The model of the main work.")
          Value(.flash).description("The fast model.")
          Value(.embedding).description("The embedding model.")
          Value(.decision).description("The model of the decisions of the router.")
        }
        .description("A model slot of the profile.")
        Enum(ModelsGraphDiskState.self, as: "ModelDiskState") {
          Value(.complete).description("Each file of the model and of its drafter is on disk.")
          Value(.partial).description("Some bytes are on disk, but not all of them.")
          Value(.missing).description("No byte is on disk. The first use downloads the model.")
        }
        .description("The disk state of a model and its drafter.")
        Enum(ModelsGraphProfileFit.self, as: "ProfileFit") {
          Value(.fits).description("The profile fits the memory budget of this machine.")
          Value(.doesNotFit).description(
            "The profile does not fit the memory budget of this machine.")
          Value(.unknown).description("The fit is not known: the endpoint has no fit estimate.")
        }
        .description("The fit of a profile against the memory budget of the machine.")
        Enum(ModelsGraphChangeReason.self, as: "ModelChangeReason") {
          Value(.profile).description("The value of profile in the settings changed.")
          Value(.disk).description(
            "The files of a model on disk changed, for example a download ended.")
        }
        .description("Why the slots of a change changed.")
        Enum(ModelsGraphProfileLayerName.self, as: "ProfileLayerName") {
          Value(.project).description(
            "The project layer of a working directory: <cwd>/.<name>/profiles/.")
          Value(.user).description("The user layer: the profiles folder of the user settings.")
          Value(.marketplace)
            .description(
              "The profiles folder of each skills marketplace: the default profiles. They are read-only."
            )
        }
        .description(
          "The kind of a layer of profile files. The first layer that has a name wins, as a whole file."
        )
        Enum(ModelsGraphChangeApplies.self, as: "ModelChangeApplies") {
          Value(.nextLaunch).description(appliesText)
          Value(.now).description("Now: the change is a fact of the disk.")
        }
        .description("When a change takes effect.")
        reasoningEffortType()
        slotModelType()
        profileModelType()
        profileLayerType()
        profileType()
        profileNoteType()
        changeType()
        addProfileInput()
        updateProfileInput()
        removeProfileInput()
      }
      .addQuery {
        Field("profiles", at: ModelsGraphResolver.profiles) {
          Argument("cwd", at: \.cwd).description(cwdDescription)
          Argument(GraphQLPage.firstArgument, at: \.first).defaultValue(ListPaging.defaultSize)
            .description(ListPaging.firstText)
          Argument(GraphQLPage.afterArgument, at: \.after).description(ListPaging.afterText)
          Argument(PageList.filterArgument, at: \.filter)
            .description(ModelsGraphProfileMetadata.filterDescription)
        }
        .description(
          "One row for each profile file that reads: the PROJECT layer of cwd, the USER layer, then the "
            + "MARKETPLACE layer; the first layer of a name wins. A file that needs a higher agent version is "
            + "not a row: diagnostics gives a finding for it. To select one, give its name to the settings "
            + "endpoint: updateSetting(input: {id: \"profile\", value: \"<name>\", level: USER}). "
            + "No read downloads or loads a model.")
        Field("profile", at: ModelsGraphResolver.profile) {
          Argument("id", at: \.id).description("The id of the profile: the name of its file.")
          Argument("cwd", at: \.cwd).description(cwdDescription)
        }
        .description("One row of the profiles query, or null when that query has no row of the id.")
        Field("profileNotes", at: ModelsGraphResolver.profileNotes) {
          Argument("cwd", at: \.cwd).description(cwdDescription)
        }
        .description(
          "An older field: use diagnostics, which also gives each other file that does not load. "
            + "One note for each profile file that this agent cannot load: its requires key names an agent "
            + "version that is higher than this agent. The profiles query does not list such a file."
        )
        diagnosticsField()
        Field("models", at: ModelsGraphResolver.models)
          .description(
            "One row for each slot of the profile that profile selects at the USER level: the first "
              + "candidate of the slot, and its storage. Read-only. No read downloads or loads a model."
          )
        Field("cursor", at: ModelsGraphResolver.cursor)
          .description(GraphQLChangeFeedText.cursor)
      }
      .addMutation {
        addProfileField()
        updateProfileField()
        removeProfileField()
        Field("saveProfile", at: ModelsGraphResolver.saveProfile) {
          Argument("name", at: \.name).description("The name of the profile: the name of its file.")
          Argument("profile", at: \.profile)
            .description(
              "The keys of the profile file: description, standard, flash, embedding, decision, context, "
                + "decisionContext, kvBits. " + profileDefaultsText
                + " " + slotValueText)
          Argument("layer", at: \.layer).description("USER or PROJECT. MARKETPLACE is read-only.")
          Argument("cwd", at: \.cwd).description(cwdDescription)
        }
        .description(
          "An older field: use addProfile for a new profile, or updateProfile for a change. Writes the whole "
            + "file of a profile, new or in place of the old file, after a check that it decodes, and gives its "
            + "row. " + appliesText)
      }
      .addSubscription {
        SubscriptionField(
          "changes",
          at: { (entry: ModelsGraphChangeLog.Entry) in
            {
              (_: ModelsGraphContext, _: ModelsGraphChangesArguments) async throws
                -> ModelsGraphChange in
              ModelsGraphChange(entry)
            }
          },
          atSub: ModelsGraphResolver.changes
        ) {
          Argument("after", at: \.after)
            .description("The cursor to resume after. None: the changes from now.")
        }
        .description(
          "A change when profile changes at the USER level or a profile file changes (reason PROFILE, "
            + "appliesAt NEXT_LAUNCH), or when the disk state of a model of a profile changes (reason DISK, "
            + "appliesAt NOW). "
            + "Read the profiles and the models again. "
            + "A cursor far behind gives the newest change of each slot. RESYNC_REQUIRED ends it for a "
            + "cursor of another run or after the newest change: follow the steps of the cursor query again."
        )
      }
      .build()
  }

  /// The `SlotModel` type.
  private static func slotModelType() -> SchemaType {
    Type(ModelsGraphSlotModel.self, as: "SlotModel") {
      Field("slot", at: \.slot).description("The slot.")
      Field("repo", at: \.repo).description(
        "The repository of the first candidate, or the location of a local model.")
      Field("path", at: \.path).description("The path inside the repository, or null.")
      Field("revision", at: \.revision).description("The pinned revision, or null.")
      Field("file", at: \.file).description(
        "The GGUF file of the model, or null for a model that is not GGUF.")
      Field("drafter", at: \.drafter).description("The MTP drafter, or null.")
      Field("sizeBytes", at: \.sizeBytes)
        .description(
          "The download size of the model and its drafter in bytes, or null when it is not known.")
      Field("presentBytes", at: \.presentBytes).description(
        "The bytes of the model and its drafter on disk.")
      Field("state", at: \.state).description("The disk state of the model and its drafter.")
      Field("candidates", at: \.candidates).description(
        "Each candidate of the slot in the profile, in order.")
      Field("active", at: \.active)
        .description("The model that runs in the slot now, or null when no agent runs.")
      Field("restartRequired", at: \.restartRequired)
        .description(
          "True when the model of the slot differs from the launch of the running agent. "
            + appliesText)
      Field("storageError", at: \.storageError)
        .description("The error of a storage read, or null. Then the size is null.")
      Field("reasoningEffort", at: \.reasoningEffort).description(reasoningEffortFieldText)
    }
    .description("The model of one slot of the selected profile.")
  }

  /// The text of the description of a `reasoningEffort` field of a model.
  private static let reasoningEffortFieldText =
    "The reasoning effort levels of the model, or null when no load on this machine probed the model. "
    + "A model gives its levels after its first load."

  /// The `ModelReasoningEffort` type. Its name is not `ReasoningEffort`,
  /// because the `settings` group has a `ReasoningEffort` type with the level
  /// names of a session, and the two groups compose into one schema.
  private static func reasoningEffortType() -> SchemaType {
    Type(ModelsGraphReasoningEffort.self, as: "ModelReasoningEffort") {
      Field("levels", at: \.levels)
        .description(
          "The levels of the model in the order of the probe, with the names of the model. Empty when the "
            + "model has no levels.")
      Field("defaultLevel", at: \.defaultLevel)
        .description(
          "The level that the model uses when no level is given, or null when the model has no levels."
        )
      Field("hasOff", at: \.hasOff).description("True when the model can turn its reasoning off.")
      Field("sessionLevels", at: \.sessionLevels)
        .description(
          "The values that the effort of a session and the setting profiles.<name>.effort take: each level "
            + "of the model. Empty when the model has no levels.")
    }
    .description(
      "The reasoning effort levels of one model, which the probe of its chat template found when it loaded."
    )
  }

  /// The `ProfileModel` type.
  private static func profileModelType() -> SchemaType {
    Type(ModelsGraphProfileModel.self, as: "ProfileModel") {
      Field("slot", at: \.slot).description("The slot.")
      Field("repo", at: \.repo).description("The repository, or the location of a local model.")
      Field("path", at: \.path).description("The path inside the repository, or null.")
      Field("revision", at: \.revision).description("The pinned revision, or null.")
      Field("file", at: \.file).description(
        "The GGUF file of the model, or null for a model that is not GGUF.")
      Field("drafter", at: \.drafter).description("The MTP drafter, or null.")
      Field("sizeBytes", at: \.sizeBytes)
        .description(
          "The download size of the model and its drafter in bytes, or null when it is not known.")
      Field("presentBytes", at: \.presentBytes).description(
        "The bytes of the model and its drafter on disk.")
      Field("state", at: \.state).description("The disk state of the model and its drafter.")
      Field("storageError", at: \.storageError)
        .description("The error of a storage read, or null. Then the size is null.")
      Field("reasoningEffort", at: \.reasoningEffort).description(reasoningEffortFieldText)
    }
    .description("The model of one slot of a profile: the first candidate of the slot.")
  }

  /// The `ProfileNote` type.
  private static func profileNoteType() -> SchemaType {
    Type(ModelsGraphProfileNote.self, as: "ProfileNote") {
      Field("name", at: \.name).description("The name of the profile.")
      Field("layer", at: \.layer).description("The layer of the file of the profile.")
      Field("path", at: \.path).description("The path of the file of the profile.")
      Field("requires", at: \.requires).description(
        "The lowest agent version that can load the profile.")
      Field("agentVersion", at: \.agentVersion).description("The version of this agent.")
      Field("text", at: \.text).description(
        "The note for a person: the name, the two versions, and what to do.")
    }
    .description(
      "A profile file that this agent cannot load, because it needs a higher agent version.")
  }

  /// The `ProfileLayer` type.
  private static func profileLayerType() -> SchemaType {
    Type(ModelsGraphProfileLayer.self, as: "ProfileLayer") {
      Field("name", at: \.name).description("The kind of the layer.")
      Field("root", at: \.root)
        .description(
          "The absolute path of the folder that holds the profiles folder of the layer, or null for a "
            + "layer with no folder.")
    }
    .description("The layer of the file of a profile.")
  }

  /// The `ModelProfile` type.
  private static func profileType() -> SchemaType {
    Type(ModelsGraphProfile.self, as: "ModelProfile") {
      Field("id", at: \.id).description("The id of the profile: the same text as the name.")
      Field("name", at: \.name).description(
        "The name: the value of profile that selects the profile.")
      Field("layer", at: \.layer).description("The layer of the file of the profile.")
      Field("marketplaceId", at: \.marketplaceId)
        .description(
          "The id of the marketplace that gives the profile: its alias, or else its repository name. Null for a "
            + "profile file of the user or the project.")
      Field("path", at: \.path).description("The absolute path of the file of the profile.")
      Field("content", at: ModelsGraphProfile.content)
        .description(
          "The full YAML text of the file that path names. To change it, give the new text as "
            + "content to updateProfile.")
      Field("diagnostics", at: ModelsGraphProfile.diagnostics)
        .description(
          "The findings of the id of the profile in each layer, for example of a file of a higher layer that does "
            + "not load, so that this profile applies.")
      Field("description", at: \.description).description("One sentence about the profile.")
      Field("selected", at: \.selected).description(
        "True when profile at the USER level names the profile.")
      Field("active", at: \.active)
        .description(
          "True when the running agent launched with the profile. False when no agent runs.")
      Field("restartRequired", at: \.restartRequired)
        .description(
          "True when the profile is selected and the running agent launched with a different one. "
            + appliesText)
      Field("models", at: \.models).description("The model of each slot.")
      Field("downloadBytes", at: \.downloadBytes)
        .description(
          "The download size of the different models and drafters of the profile in bytes, each model counted one "
            + "time, or null when a size is not known.")
      Field("presentBytes", at: \.presentBytes)
        .description("The bytes of the different models and drafters of the profile on disk.")
      Field("state", at: \.state)
        .description(
          "COMPLETE when each model is complete, MISSING when no byte is on disk, else PARTIAL.")
      Field("fit", at: \.fit).description(
        "The fit of the profile against the memory budget of this machine.")
      Field("requiredBytes", at: \.requiredBytes)
        .description(
          "The memory that the profile needs in bytes, also when it does not fit: then the smallest budget from "
            + "which it fits, more than budgetBytes. Null when the estimate cannot compute it; unknownNeedReason "
            + "then says why.")
      Field("unknownNeedReason", at: \.unknownNeedReason)
        .description(
          "Why the estimate cannot compute requiredBytes: MODEL_NOT_SIZED (a model of the profile cannot be "
            + "sized), NO_CANDIDATE (a slot names no model), CANCELLED (the estimate was cancelled) or "
            + "ROUTER_UNAVAILABLE (the Router cannot be built). Null when requiredBytes is known or no estimate ran.")
      Field("budgetBytes", at: \.budgetBytes)
        .description("The memory budget of this machine in bytes, or null when no estimate ran.")
      Field("fitError", at: \.fitError)
        .description(
          "Why the profile does not fit: the budget is too small, or a model could not be sized. Null when it fits."
        )
      Field("contextTokens", at: \.contextTokens)
        .description(
          "The context window of requiredBytes in tokens: the window of the fit, or for a profile that does not "
            + "fit the smallest window that the fit search tries. Null when requiredBytes is null.")
      Field("defaultOrder", at: \.defaultOrder)
        .description(
          "The place of the profile in the default list of the marketplace, 0 for the first; the list goes from "
            + "the largest profile to the smallest. Null when the profile is not a default profile.")
      Field("reasoningEffort", at: \.reasoningEffort)
        .description(
          "The reasoning effort levels of the standard model of the profile: the values of the setting "
            + "profiles.<name>.effort. Null when no load on this machine probed that model.")
    }
    .description("One profile: the models of the four slots, which the user selects together.")
  }

  /// The `ModelChange` type.
  private static func changeType() -> SchemaType {
    Type(ModelsGraphChange.self, as: "ModelChange") {
      Field("cursor", at: \.cursor).description(
        "The cursor that resumes the subscription after this change.")
      Field("at", at: \.at).description("The time of the change.")
      Field("added", at: \.added).description(
        "None: the four slots are always there. Read the profiles again.")
      Field("changed", at: \.changed)
        .description(
          "The slots of the selected profile that changed, by their key: standard, flash, embedding or decision. "
            + "A DISK change of a model of an other profile names no slot.")
      Field("removed", at: \.removed).description("None.")
      Field("reason", at: \.reason).description("Why the slots changed.")
      Field("appliesAt", at: \.appliesAt).description("When the change takes effect.")
    }
    .description("One change of the models of the slots.")
  }
}

import Foundation
import FoundationModelsExtras
import GraphQL
import Graphiti
import OrderedCollections

// The GraphQL schema of the `settings` endpoint (ACPA-17): the enums, the
// object types, the arguments, the resolver and the Graphiti API over one
// `SettingsEngine`.

// MARK: - Enums

/// A level that a mutation of the `settings` endpoint changes.
enum SettingsGraphLevel: String, Codable, CaseIterable, Sendable {
  /// The user level. It applies to each session.
  case user = "USER"

  /// The session level of one working directory. It wins over the user
  /// level.
  case session = "SESSION"

  /// Gives the level of an event of the store.
  ///
  /// - Parameter level: The level of the store.
  init(_ level: SettingsLevel) {
    switch level {
    case .user:
      self = .user
    case .session:
      self = .session
    }
  }

  /// Gives the level of the store.
  ///
  /// - Parameter cwd: The working directory that names the session level,
  ///   or `nil` when the call gives no working directory. The user level
  ///   needs no working directory.
  /// - Returns: The level of the store.
  /// - Throws: ``SettingsGraphError/missingWorkingDirectory`` for the
  ///   session level with no working directory.
  func storeLevel(cwd: URL?) throws -> SettingsLevel {
    switch self {
    case .user:
      return .user
    case .session:
      guard let cwd else {
        throw SettingsGraphError.missingWorkingDirectory
      }
      return .session(cwd)
    }
  }
}

/// The layer that set a merged value, as the `settings` endpoint names it.
enum SettingsGraphLayer: String, Codable, CaseIterable, Sendable {
  /// The builtin configuration file of the agent.
  case builtin = "BUILTIN"

  /// A cached remote skill marketplace layer.
  case marketplace = "MARKETPLACE"

  /// The defaults folder that `<NAME>_DEFAULTS_DIR` names.
  case defaults = "DEFAULTS"

  /// The user level.
  case user = "USER"

  /// The session level of the working directory.
  case session = "SESSION"

  /// Gives the layer of a layer name of the configuration.
  ///
  /// - Parameter name: The layer name.
  init(_ name: ConfigurationLayerName) {
    switch name {
    case .builtin:
      self = .builtin
    case .marketplace:
      self = .marketplace
    case .defaults:
      self = .defaults
    case .user:
      self = .user
    case .project:
      self = .session
    }
  }
}

// MARK: - Object types

/// The `Secret` object: one secret key inside a setting, with no value.
struct SettingsGraphSecret: Codable, Sendable {
  /// The dotted key path of the secret key.
  let keyPath: String

  /// The reference name, or `nil` for a literal that the endpoint does not
  /// show.
  let reference: String?

  /// `true` when the secret store has an item for the reference, or `nil`
  /// when the result of a mutation does not know it (the secret store
  /// could not read the item after the change).
  let hasValue: Bool?
}

/// The `Setting` object: the merged value of one key and its layer.
struct SettingsGraphSetting: Codable, Sendable {
  /// The key path of the setting.
  let keyPath: [String]

  /// The merged value as JSON, with no secret value. A key that holds
  /// `null` gives `null`.
  let value: Map?

  /// The layer that set the value.
  let level: SettingsGraphLayer

  /// Each secret key inside the value.
  let secrets: [SettingsGraphSecret]

  /// Makes the object of a reading of the engine.
  ///
  /// - Parameter reading: The reading.
  init(_ reading: SettingsReading) {
    keyPath = reading.keyPath
    value = reading.value.graphQLMap
    level = SettingsGraphLayer(reading.level)
    secrets = reading.secrets.map { secret in
      SettingsGraphSecret(
        keyPath: secret.keyPath, reference: secret.reference, hasValue: secret.hasValue)
    }
  }
}

/// The `SettingsChange` object: one change of the settings, in the shape of
/// rule 9 (`cursor`, `at`, `added`, `changed`, `removed`), with the level,
/// the working directory and the key path of the change as more fields.
struct SettingsGraphChange: Codable, Sendable {
  /// The cursor that resumes `changes(after:)` after this change.
  let cursor: String

  /// The time of the change.
  let at: DateTime

  /// The dotted key path of each key that the change added.
  let added: [ToolkitID]

  /// The dotted key path of each key that the change changed.
  let changed: [ToolkitID]

  /// The dotted key path of each key that the change removed.
  let removed: [ToolkitID]

  /// The level that changed.
  let level: SettingsGraphLevel

  /// The working directory of a session level, or `nil` for the user level.
  let cwd: String?

  /// The changed key path, or `nil` when the store read the file of the
  /// level again.
  let keyPath: [String]?

  /// Makes the object of one entry of the change log.
  ///
  /// - Parameter entry: The entry: its cursor, its time and its change.
  init(_ entry: SettingsEngine.LoggedEntry) {
    let change = entry.event.change
    let ids = entry.event.ids
    cursor = entry.cursor
    at = DateTime(entry.at)
    added = ids.added.map(ToolkitID.init(_:))
    changed = ids.changed.map(ToolkitID.init(_:))
    removed = ids.removed.map(ToolkitID.init(_:))
    level = SettingsGraphLevel(change.level)
    cwd = change.level.workingDirectory?.path
    keyPath = change.keyPath
  }
}

/// The kind of an entry whose secret is tied to its address (card
/// ^m9df7c5), as the `settings` endpoint names it.
enum SettingsGraphSecretAddressKind: String, Codable, CaseIterable, Sendable {
  /// A server of the `tools.mcp` list.
  case mcpServer = "MCP_SERVER"

  /// A key of `tools.web.apiKeys`.
  case webAPIKey = "WEB_API_KEY"

  /// The `cluster` section.
  case cluster = "CLUSTER"

  /// Gives the kind of an entry of the record.
  ///
  /// - Parameter kind: The kind of the entry.
  init(_ kind: SecretAddressEntry.Kind) {
    switch kind {
    case .mcpServer:
      self = .mcpServer
    case .webAPIKey:
      self = .webAPIKey
    case .cluster:
      self = .cluster
    }
  }
}

/// The `SecretAddressProblem` object: an entry whose address now is not the
/// address that a person recorded (card ^m9df7c5). The entry gets no secret
/// until a person confirms the address. It holds no secret value.
struct SettingsGraphSecretAddress: Codable, Sendable {
  /// The dotted key path of the entry, such as `tools.mcp.github` or
  /// `cluster`.
  let keyPath: String

  /// The kind of the entry.
  let kind: SettingsGraphSecretAddressKind

  /// The name of the entry that a person reads.
  let name: String

  /// The text of the address of the entry now, as the person reads it.
  let address: String

  /// The hosts of the `cluster` section now, as the file has them, or `nil`
  /// for an entry of another kind and for a section with no `hosts` key.
  let hosts: [String]?

  /// Makes the object of a changed address of the store.
  ///
  /// - Parameter problem: The changed address.
  init(_ problem: SecretAddressProblem) {
    keyPath = problem.entry.keyPath
    kind = SettingsGraphSecretAddressKind(problem.entry.kind)
    name = problem.entry.name
    address = problem.entry.address.text
    hosts = problem.hosts
  }
}

/// The `SettingsProblem` object: the load error of one level, whose file did
/// not read, render or parse after an outside write, or an entry of a level
/// whose address is not the recorded address. It holds no text of the file
/// and no secret value.
struct SettingsGraphProblem: Codable, Sendable {
  /// The level of the file.
  let level: SettingsGraphLevel

  /// The working directory of a session level, or `nil` for the user level.
  let cwd: String?

  /// The path of the `config.yaml` of the level.
  let path: String

  /// The 1-based line of the error, or `nil` when the error has no line.
  let line: Int?

  /// The reason of the error, or the text of a changed address.
  let message: String

  /// The entry whose address is not the recorded address, or `nil` for a
  /// load error.
  let secretAddress: SettingsGraphSecretAddress?

  /// The id of the problem in the page of `diagnostics`: the path of the
  /// file of the level, which has one load error, then the key path of the
  /// entry of a changed address, which is one entry of that file.
  var id: String {
    secretAddress.map { "\(path)#\($0.keyPath)" } ?? path
  }

  /// Makes the object of a load error of the store.
  ///
  /// - Parameter error: The load error.
  init(_ error: SettingsLoadError) {
    level = SettingsGraphLevel(error.level)
    cwd = error.level.workingDirectory?.path
    path = error.path
    line = error.line
    message = error.message
    secretAddress = nil
  }

  /// Makes the object of a changed address of the store.
  ///
  /// - Parameter problem: The changed address.
  init(_ problem: SecretAddressProblem) {
    level = SettingsGraphLevel(problem.level)
    cwd = problem.level.workingDirectory?.path
    path = problem.path
    line = nil
    message = problem.warning.description
    secretAddress = SettingsGraphSecretAddress(problem)
  }
}

extension KeyedChangeLogEntry where Event == SettingsLoggedChange, Key == SettingsChangeKey {
  /// Resolves one event of `Subscription.changes`.
  ///
  /// - Parameters:
  ///   - context: The context of the subscription.
  ///   - arguments: The arguments of the subscription.
  /// - Returns: The object of the change.
  func graphQLChange(
    context _: SettingsGraphContext, arguments _: SettingsGraphChangesArguments
  ) async throws -> SettingsGraphChange {
    SettingsGraphChange(self)
  }
}

// MARK: - Arguments

/// The arguments of `Query.setting`, the standard `show` of the group
/// `settings`.
struct SettingsGraphSettingArguments: Codable, Sendable {
  /// The id of the setting: its dotted key path (``SettingsKeyPathID``).
  let id: ToolkitID

  /// The absolute path of the working directory of the session, or `nil`
  /// for the session folder of the call, or for the user level only when
  /// the call has no session folder
  /// (``SettingsGraphContext/workingDirectory(given:)``).
  let cwd: String?
}

/// The `UpdateSettingInput` input object of `Mutation.updateSetting`, the
/// standard `update` of the group `settings`.
struct SettingsGraphUpdateInput: Codable, Sendable {
  /// The id of the setting: its dotted key path (``SettingsKeyPathID``).
  let id: ToolkitID

  /// The new value, or `nil` when the call gives `null`. The resolver
  /// refuses `nil` with ``SettingsGraphError/nullValue(keyPath:)``, thus
  /// the error tells the call to use `clearSetting`.
  let value: Map?

  /// The level that gets the value, or `nil` for the narrowest level that
  /// the call reaches (``SettingsGraphResolver/defaultLevel(cwd:)``).
  let level: SettingsGraphLevel?

  /// The absolute path of the working directory of the session, or `nil`
  /// for the session folder of the call, or for no working directory when
  /// the call has no session folder: then only a user level change works
  /// (``SettingsGraphContext/workingDirectory(given:)``).
  let cwd: String?
}

/// The arguments of `Mutation.updateSetting`.
struct SettingsGraphUpdateArguments: Codable, Sendable {
  /// The input object of the mutation.
  let input: SettingsGraphUpdateInput
}

/// The `ClearSettingInput` input object of `Mutation.clearSetting`.
struct SettingsGraphClearInput: Codable, Sendable {
  /// The id of the setting: its dotted key path (``SettingsKeyPathID``).
  let id: ToolkitID

  /// The level that loses the key.
  let level: SettingsGraphLevel

  /// The absolute path of the working directory of the session, or `nil`
  /// for the session folder of the call, or for no working directory when
  /// the call has no session folder: then only a user level change works
  /// (``SettingsGraphContext/workingDirectory(given:)``).
  let cwd: String?
}

/// The arguments of `Mutation.clearSetting`.
struct SettingsGraphClearArguments: Codable, Sendable {
  /// The input object of the mutation.
  let input: SettingsGraphClearInput
}

/// The arguments of `Subscription.changes`.
struct SettingsGraphChangesArguments: Codable, Sendable {
  /// The cursor to resume after, or `nil` for the new changes only.
  let after: String?

  /// The absolute path of the working directory whose session level the
  /// subscription watches, or `nil` for the user level only.
  let cwd: String?
}

/// The arguments of `Query.cursor`.
struct SettingsGraphCursorArguments: Codable, Sendable {
  /// The absolute path of the working directory whose session level the
  /// read starts to watch, or `nil` for the session folder of the call, or
  /// for the user level only when the call has no session folder
  /// (``SettingsGraphContext/workingDirectory(given:)``).
  let cwd: String?
}

/// The arguments of `Query.problems`, the standard `diagnostics` of the
/// group `settings`.
struct SettingsGraphProblemsArguments: Codable, Sendable {
  /// The absolute path of the working directory whose session level the
  /// read gives with the user level, or `nil` for the session folder of the
  /// call, or for the user level only when the call has no session folder
  /// (``SettingsGraphContext/workingDirectory(given:)``).
  let cwd: String?

  /// The size of the page, or `nil` for the default size
  /// (`ListPaging.defaultSize`).
  var first: Int?

  /// The cursor of the page, or `nil` for the first page.
  var after: String?

  /// The page request of `first` and `after`.
  ///
  /// - Returns: The request.
  /// - Throws: `PageError` for a size or a cursor that does not read.
  func pageRequest() throws -> PageRequest {
    try PageArguments(first: first, after: after).request()
  }
}

// MARK: - Resolver and context

/// The context of one call of the `settings` endpoint.
struct SettingsGraphContext: GraphQLRunContext {
  /// The warnings of the call.
  let warnings = ResponseWarnings()

  /// The client that makes the call, or `nil` for the agent, for example
  /// the ``SettingsTool`` of a session.
  let viewer: GraphQLViewer?

  /// The absolute path of the session folder of a call of the
  /// ``SettingsTool`` of a session, or `nil` for a call of the endpoint,
  /// which serves each session.
  let sessionDirectory: String?

  /// The reasoning effort control and the session of a call of the
  /// ``SettingsTool`` of a live session (D218), or `nil` for a call with no
  /// session.
  let reasoningEffort: SessionReasoningEffortAccess?

  /// Refuses a change of a client with the trust `external`. Each mutation
  /// calls this check first, before it reads its input.
  ///
  /// - Throws: `GraphQLToolkitError.externalClientReadOnly` for a viewer
  ///   with the trust `external`.
  func requireMutationAccess() throws {
    try GraphQLViewer.requireMutationAccess(for: viewer)
  }

  /// Refuses a read of a client with the trust `external`. Each root field
  /// that reads the settings calls this check first, before it reads its
  /// arguments: a setting can hold the `env` of an MCP server, and the
  /// session level of a folder that the client does not own. A device of
  /// the user and a call with no viewer read each setting.
  ///
  /// - Throws: ``SettingsGraphError/untrustedClient`` for a viewer with the
  ///   trust `external`.
  func requireReadAccess() throws {
    guard viewer?.trust != .external else {
      throw SettingsGraphError.untrustedClient
    }
  }

  /// The reasoning effort access of the call.
  ///
  /// - Returns: The access.
  /// - Throws: ``SettingsGraphError/noSessionReasoningEffort`` when the call
  ///   has no session.
  func requiredReasoningEffort() throws -> SessionReasoningEffortAccess {
    guard let reasoningEffort else {
      throw SettingsGraphError.noSessionReasoningEffort
    }
    return reasoningEffort
  }

  /// Gives the working directory of one field of the call.
  ///
  /// A call of the endpoint can omit `cwd`: then no working directory
  /// applies, a read gives the user level, and the engine refuses a session
  /// level change (``SettingsGraphError/missingWorkingDirectory``). A call
  /// of the tool of a session can omit `cwd`, and then the session folder
  /// applies. A `cwd` that the tool of a session gets must name its session
  /// folder, thus a session level write always goes to the cwd of that
  /// session. A relative `cwd` goes to the engine as it is, and the engine
  /// refuses it.
  ///
  /// - Parameter cwd: The `cwd` argument of the field, or `nil`.
  /// - Returns: The path of the working directory, or `nil` when a call of
  ///   the endpoint gives no `cwd`.
  /// - Throws: ``SettingsGraphError/otherSessionWorkingDirectory(path:)``
  ///   when the `cwd` is an absolute path of a folder that is not the
  ///   session folder.
  func workingDirectory(given cwd: String?) throws -> String? {
    guard let sessionDirectory else {
      return cwd
    }
    guard let cwd else {
      return sessionDirectory
    }
    guard SessionSetup.isAbsolute(cwd) else {
      return cwd
    }
    guard Self.resolvedPath(of: cwd) == Self.resolvedPath(of: sessionDirectory) else {
      throw SettingsGraphError.otherSessionWorkingDirectory(path: cwd)
    }
    return sessionDirectory
  }

  /// Gives the path of a folder with each symbolic link resolved, so that
  /// two spellings of one folder (for example with and with no `/private`)
  /// compare equal.
  ///
  /// - Parameter path: The absolute path of the folder.
  /// - Returns: The resolved path.
  private static func resolvedPath(of path: String) -> String {
    URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath().path
  }
}

/// The root resolver of the `settings` endpoint over the engine.
struct SettingsGraphResolver: Sendable {
  /// The code of the warning in `extensions.warnings` that tells that a
  /// mutation is saved, but its read after the change did not complete.
  static let readBackWarningCode = "READ_AFTER_CHANGE_INCOMPLETE"

  /// The level of an update that names no level: the narrowest level that
  /// the call reaches. A wider write must name its level.
  ///
  /// - Parameter cwd: The working directory of the call
  ///   (``SettingsGraphContext/workingDirectory(given:)``), or `nil`.
  /// - Returns: The session level when a working directory applies, else the
  ///   user level.
  static func defaultLevel(cwd: String?) -> SettingsGraphLevel {
    cwd == nil ? .user : .session
  }

  /// The engine of the settings.
  let engine: SettingsEngine

  /// Resolves `Query.sections`.
  ///
  /// - Parameter context: The context of the call.
  /// - Returns: The sections of the settings.
  /// - Throws: ``SettingsGraphError/untrustedClient`` for a viewer with the
  ///   trust `external`.
  func sections(context: SettingsGraphContext, arguments _: NoArguments) throws -> [String] {
    try context.requireReadAccess()
    return SettingsEngine.sections
  }

  /// Resolves `Query.setting`.
  ///
  /// - Parameters:
  ///   - context: The context of the call, which gives the working
  ///     directory when the call gives no `cwd`.
  ///   - arguments: The key path and the working directory.
  /// - Returns: The setting, or `nil` when no layer has the key.
  /// - Throws: ``SettingsGraphError/untrustedClient`` for a viewer with the
  ///   trust `external`, and what
  ///   ``SettingsGraphContext/workingDirectory(given:)`` and
  ///   ``SettingsEngine/setting(at:cwd:)`` throw.
  func setting(
    context: SettingsGraphContext, arguments: SettingsGraphSettingArguments
  ) async throws -> SettingsGraphSetting? {
    try context.requireReadAccess()
    return try await mergedSetting(
      at: SettingsKeyPathID.keyPath(of: arguments.id),
      cwd: context.workingDirectory(given: arguments.cwd))
  }

  /// The entries whose address is not the recorded address, for the `problems` query.
  ///
  /// A level whose file does not load has no tree to read the entries from: the store keeps no
  /// last good tree of a level that no subscription follows. Then the list has the load error of
  /// that level (``SettingsEngine/problems(cwd:)``), and no entry of the levels.
  ///
  /// - Parameter cwd: The working directory of the session, or `nil` for the user level only.
  /// - Returns: The problems of the changed entries, or none when a level does not load.
  /// - Throws: What ``SettingsEngine/secretAddressProblems(cwd:)`` throws, but
  ///   ``SettingsGraphError/levelNotLoaded(_:)``.
  private func secretAddressProblems(cwd: String?) async throws -> [SettingsGraphProblem] {
    do {
      return try await engine.secretAddressProblems(cwd: cwd).map(SettingsGraphProblem.init)
    } catch SettingsGraphError.levelNotLoaded {
      return []
    }
  }

  /// Resolves `Query.problems`.
  ///
  /// - Parameters:
  ///   - context: The context of the call, which gives the working
  ///     directory when the call gives no `cwd`.
  ///   - arguments: The working directory.
  /// - Returns: The load error of each level, the user level first, then
  ///   each entry whose address is not the recorded address.
  /// - Throws: ``SettingsGraphError/untrustedClient`` for a viewer with the
  ///   trust `external`, and what
  ///   ``SettingsGraphContext/workingDirectory(given:)``,
  ///   ``SettingsEngine/problems(cwd:)`` and
  ///   ``SettingsEngine/secretAddressProblems(cwd:)`` throw.
  func problems(
    context: SettingsGraphContext, arguments: SettingsGraphProblemsArguments
  ) async throws -> Page<SettingsGraphProblem> {
    try context.requireReadAccess()
    let cwd = try context.workingDirectory(given: arguments.cwd)
    let loadErrors = try await engine.problems(cwd: cwd).map(SettingsGraphProblem.init)
    let problems = try await loadErrors + secretAddressProblems(cwd: cwd)
    // The working directory is a part of the identity of the list: a cursor of another session
    // level gives INVALID_CURSOR.
    return try ListPaging.page(
      of: problems, id: \.id, order: nil, request: arguments.pageRequest(),
      list: PageList("problems", parts: cwd.map { [$0] } ?? []))
  }

  /// Resolves `Mutation.updateSetting`.
  ///
  /// A call of a person (a viewer of a device of the user) records the
  /// address of each secret entry that it writes (``SettingsPersonWrite``,
  /// card ^m9df7c5). A call with no viewer records none.
  ///
  /// A failure of the read after the change does not fail the mutation,
  /// because the change is saved before that read. Then the result has an
  /// unknown part, as ``settingAfterChange(at:cwd:context:)`` tells.
  ///
  /// - Parameters:
  ///   - context: The context of the call, which gives the working
  ///     directory when the call gives no `cwd`, and gets the warning of a
  ///     read after the change that did not complete.
  ///   - arguments: The input object: the key path, the value, the level
  ///     and the working directory.
  /// - Returns: The merged setting after the change, or `nil` when no layer
  ///   has the key or when the read after the change failed as a whole.
  /// - Throws: `GraphQLToolkitError.externalClientReadOnly` for a viewer
  ///   with the trust `external`, ``SettingsGraphError/nullValue(keyPath:)``
  ///   for a `null` value, and what ``SettingsGraphContext/workingDirectory(given:)`` and
  ///   ``SettingsEngine/set(_:at:level:cwd:)`` throw. The change is then not
  ///   saved.
  func updateSetting(
    context: SettingsGraphContext, arguments: SettingsGraphUpdateArguments
  ) async throws -> SettingsGraphSetting? {
    try context.requireMutationAccess()
    let input = arguments.input
    let keyPath = try SettingsKeyPathID.keyPath(of: input.id)
    guard let value = input.value, value != .null else {
      throw SettingsGraphError.nullValue(keyPath: input.id.text)
    }
    let cwd = try context.workingDirectory(given: input.cwd)
    let level = input.level ?? Self.defaultLevel(cwd: cwd)
    try await SettingsPersonWrite.run(as: context.viewer) {
      try await engine.set(YAMLValue(graphQLMap: value), at: keyPath, level: level, cwd: cwd)
    }
    return await settingAfterChange(at: keyPath, cwd: cwd, context: context)
  }

  /// Resolves `Mutation.clearSetting`.
  ///
  /// A call of a person (a viewer of a device of the user) records the
  /// address of each secret entry that it writes (``SettingsPersonWrite``,
  /// card ^m9df7c5). A call with no viewer records none.
  ///
  /// A failure of the read after the change does not fail the mutation,
  /// because the change is saved before that read. Then the result has an
  /// unknown part, as ``settingAfterChange(at:cwd:context:)`` tells.
  ///
  /// - Parameters:
  ///   - context: The context of the call, which gives the working
  ///     directory when the call gives no `cwd`, and gets the warning of a
  ///     read after the change that did not complete.
  ///   - arguments: The input object: the key path, the level and the
  ///     working directory.
  /// - Returns: The merged setting after the change, or `nil` when no layer
  ///   has the key or when the read after the change failed as a whole.
  /// - Throws: `GraphQLToolkitError.externalClientReadOnly` for a viewer
  ///   with the trust `external`, and what
  ///   ``SettingsGraphContext/workingDirectory(given:)`` and
  ///   ``SettingsEngine/clear(at:level:cwd:)`` throw. The change is then not
  ///   saved.
  func clearSetting(
    context: SettingsGraphContext, arguments: SettingsGraphClearArguments
  ) async throws -> SettingsGraphSetting? {
    try context.requireMutationAccess()
    let input = arguments.input
    let keyPath = try SettingsKeyPathID.keyPath(of: input.id)
    let cwd = try context.workingDirectory(given: input.cwd)
    try await SettingsPersonWrite.run(as: context.viewer) {
      try await engine.clear(at: keyPath, level: input.level, cwd: cwd)
    }
    return await settingAfterChange(at: keyPath, cwd: cwd, context: context)
  }

  /// Reads the merged setting of one key for the query.
  ///
  /// - Parameters:
  ///   - keyPath: The key path.
  ///   - cwd: The absolute path of the working directory of the session, or
  ///     `nil` for the user level only.
  /// - Returns: The setting, or `nil` when no layer has the key.
  /// - Throws: What ``SettingsEngine/setting(at:cwd:)`` throws.
  private func mergedSetting(at keyPath: [String], cwd: String?) async throws
    -> SettingsGraphSetting?
  {
    try await engine.setting(at: keyPath, cwd: cwd).map(SettingsGraphSetting.init)
  }

  /// Reads the merged setting of one key after a mutation that the store
  /// saved, for the result of the mutation.
  ///
  /// This read never fails the mutation, because the change is already
  /// saved, and a client that gets an error can make the same change again.
  /// A part that the read cannot get is unknown in the result:
  ///
  /// - A secret that the secret store cannot read has `hasValue: null`.
  /// - A read that fails as a whole, for example for a level file that the
  ///   store cannot read, gives a `null` result.
  ///
  /// In both cases the read adds a warning with the code
  /// ``readBackWarningCode`` to `extensions.warnings`, and writes a log
  /// record with the key path and the case of the error, never a value.
  ///
  /// - Parameters:
  ///   - keyPath: The key path.
  ///   - cwd: The absolute path of the working directory of the session, or
  ///     `nil` for the user level only.
  ///   - context: The context of the call, which gets the warning.
  /// - Returns: The setting, or `nil` when no layer has the key or when the
  ///   read failed as a whole.
  private func settingAfterChange(
    at keyPath: [String], cwd: String?, context: SettingsGraphContext
  ) async -> SettingsGraphSetting? {
    do {
      let reading = try await engine.settingAfterChange(at: keyPath, cwd: cwd)
      if let reading, !reading.isComplete {
        await Self.warnOfIncompleteRead(of: keyPath, in: context)
      }
      return reading.map(SettingsGraphSetting.init)
    } catch {
      SettingsEngine.logIncompleteReadAfterChange(of: keyPath.joined(separator: "."), error: error)
      await Self.warnOfIncompleteRead(of: keyPath, in: context)
      return nil
    }
  }

  /// Adds the warning of a read after a saved change that did not complete.
  ///
  /// - Parameters:
  ///   - keyPath: The key path of the change.
  ///   - context: The context of the call.
  private static func warnOfIncompleteRead(of keyPath: [String], in context: SettingsGraphContext)
    async
  {
    await context.warnings.add(
      "The change of \(keyPath.joined(separator: ".")) is saved, but the read of the setting after the change "
        + "did not complete. A null result or a null hasValue is unknown. Do not make the change again. "
        + "Read the setting with the setting query.",
      code: readBackWarningCode)
  }

  /// Resolves `Query.reasoningEffort` (D218).
  ///
  /// - Parameter context: The context of the call, which gives the session
  ///   of a tool call.
  /// - Returns: The level of the session and the levels of its model.
  /// - Throws: ``SettingsGraphError/untrustedClient`` for a viewer with the
  ///   trust `external`, and
  ///   ``SettingsGraphError/noSessionReasoningEffort`` for a call that is not
  ///   a call of the tool of a live session.
  func reasoningEffort(context: SettingsGraphContext, arguments _: NoArguments) async throws
    -> SettingsGraphReasoningEffort
  {
    try context.requireReadAccess()
    let access = try context.requiredReasoningEffort()
    return try await access.control.reasoningEffort(of: access.session)
  }

  /// Resolves `Mutation.setReasoningEffort` (D218): the level of the session
  /// of the tool call changes from its next turn.
  ///
  /// - Parameters:
  ///   - context: The context of the call, which gives the session of a
  ///     tool call.
  ///   - arguments: The input object: the new level.
  /// - Returns: The level of the session and the levels of its model after
  ///   the change.
  /// - Throws: `GraphQLToolkitError.externalClientReadOnly` for a viewer
  ///   with the trust `external`,
  ///   ``SettingsGraphError/noSessionReasoningEffort`` for a call
  ///   that is not a call of the tool of a live session,
  ///   ``SettingsGraphError/unknownReasoningEffort(level:levels:)`` for a
  ///   level that is not a level of the model, and the error of Router when
  ///   it cannot change the level.
  func setReasoningEffort(
    context: SettingsGraphContext, arguments: SettingsGraphSetReasoningEffortArguments
  ) async throws -> SettingsGraphReasoningEffort {
    try context.requireMutationAccess()
    let access = try context.requiredReasoningEffort()
    return try await access.control.setReasoningEffort(arguments.input.level, of: access.session)
  }

  /// Resolves `Query.cursor`.
  ///
  /// - Parameters:
  ///   - context: The context of the call, which gives the working
  ///     directory when the call gives no `cwd`.
  ///   - arguments: The working directory to watch.
  /// - Returns: The cursor of the newest change.
  /// - Throws: ``SettingsGraphError/untrustedClient`` for a viewer with the
  ///   trust `external`, and what
  ///   ``SettingsGraphContext/workingDirectory(given:)`` and
  ///   ``SettingsEngine/cursor(cwd:)`` throw.
  func cursor(context: SettingsGraphContext, arguments: SettingsGraphCursorArguments) async throws
    -> String
  {
    try context.requireReadAccess()
    return try await engine.cursor(cwd: context.workingDirectory(given: arguments.cwd))
  }

  /// Resolves the source of `Subscription.changes`.
  ///
  /// - Parameters:
  ///   - context: The context of the call.
  ///   - arguments: The cursor to resume after and the working directory
  ///     to watch.
  /// - Returns: The stream of each entry of the change log.
  /// - Throws: ``SettingsGraphError/untrustedClient`` for a viewer with the
  ///   trust `external`, and what ``SettingsEngine/changes(after:cwd:)``
  ///   throws.
  func changes(
    context: SettingsGraphContext, arguments: SettingsGraphChangesArguments
  ) async throws -> AsyncThrowingStream<SettingsEngine.LoggedEntry, Error> {
    try context.requireReadAccess()
    return try await engine.changes(after: arguments.after, cwd: arguments.cwd)
  }
}

// MARK: - The API

/// The Graphiti engine of the `settings` endpoint.
struct SettingsGraphAPI: API {
  /// The text of the description of a `keyPath` argument.
  private static let idDescription =
    "The id of the setting: its dotted key path from the root, for example compaction.trigger. The first "
    + "key is a section."

  /// The text of the description of a `cwd` argument.
  private static let cwdDescription =
    "The absolute path of the working directory of the session. It names the session level. A call of the "
    + "settings endpoint can omit it: then a read gives the USER level over the builtin layers, a USER change "
    + "needs no cwd, and a SESSION change is refused. The settings tool of a session can omit it: the folder "
    + "of that session applies, and a different folder is refused."

  /// The text of the description of a `level` argument.
  private static let levelDescription = "The level that the mutation changes."

  /// The text of the description of the `level` of an update.
  private static let updateLevelDescription =
    "The level that the mutation changes. Omit it for the narrowest level that the call reaches: SESSION "
    + "when a working directory applies, else USER. A wider level must be named."

  /// The text of the description of the setting that a mutation gives.
  private static let resultDescription =
    "The merged setting after the change, or null when no layer has the key. The change is saved before the "
    + "read of this result. When that read does not complete, the mutation does not fail: a part that the read "
    + "could not get is null, and extensions.warnings has the code "
    + "\(SettingsGraphResolver.readBackWarningCode)."

  /// The root resolver.
  let resolver: SettingsGraphResolver

  /// The schema.
  let schema: Schema<SettingsGraphResolver, SettingsGraphContext>

  /// Builds the schema over an engine.
  ///
  /// - Parameter engine: The engine of the settings.
  /// - Throws: An error of the schema builder.
  init(engine: SettingsEngine) throws {
    resolver = SettingsGraphResolver(engine: engine)
    schema = try Self.makeSchema()
  }

  /// The schema in SDL, with no engine: the schema-only group of the endpoint reads it
  /// (``SettingsGraph/schemaOnlyGroup()``).
  ///
  /// - Returns: The SDL.
  /// - Throws: An error of the schema builder.
  static func schemaText() throws -> String {
    printSchema(schema: try makeSchema().schema)
  }

  /// Builds the schema. The schema reads no engine: each resolver gets the engine of its call.
  ///
  /// - Returns: The schema.
  /// - Throws: An error of the schema builder.
  private static func makeSchema() throws -> Schema<SettingsGraphResolver, SettingsGraphContext> {
    try SchemaBuilder(SettingsGraphResolver.self, SettingsGraphContext.self)
      .addToolkitScalars()
      .addToolkitIDScalar()
      .add {
        Enum(SettingsGraphLevel.self, as: "SettingLevel") {
          Value(.user).description("The user level. It applies to each session.")
          Value(.session).description(
            "The session level of one working directory. It wins over USER.")
        }
        .description("A level that a mutation changes.")
        Enum(SettingsGraphLayer.self, as: "SettingLayer") {
          Value(.builtin).description("The builtin configuration of the agent.")
          Value(.marketplace).description("A cached remote skill marketplace.")
          Value(.defaults).description("The defaults folder of the host.")
          Value(.user).description("The user level.")
          Value(.session).description("The session level of the working directory.")
        }
        .description("The layer that set a merged value.")
        Type(SettingsGraphSecret.self, as: "Secret") {
          Field("keyPath", at: \.keyPath).description("The dotted key path of the secret key.")
          Field("reference", at: \.reference)
            .description(
              "The name of the keychain: reference, or null for a literal that is not shown.")
          Field("hasValue", at: \.hasValue)
            .description(
              "True when the secret store has an item for the reference. Null in the result of a "
                + "mutation when the secret store could not read the item: the value is unknown.")
        }
        .description("One secret key inside a setting. The endpoint never gives a secret value.")
        Type(SettingsGraphSetting.self, as: "Setting") {
          Field("keyPath", at: \.keyPath).description("The key path of the setting.")
          Field("value", at: \.value)
            .description("The merged value. A literal secret shows as <redacted>.")
          Field("level", at: \.level).description("The layer that set the value.")
          Field("secrets", at: \.secrets).description("Each secret key inside the value.")
        }
        .description(
          "The merged value of one key for a session, or of the USER level when no cwd applies, and the "
            + "layer that set it.")
        Type(SettingsGraphChange.self, as: "SettingsChange") {
          Field("cursor", at: \.cursor)
            .description(
              "The cursor of this change. changes(after:) with it resumes after this change.")
          Field("at", at: \.at).description("The time of the change.")
          Field("added", at: \.added)
            .description(
              "The dotted key path of each key that the change added: it had no value on the level."
            )
          Field("changed", at: \.changed)
            .description(
              "The dotted key path of each key that the change changed. A change of a file names each "
                + "leaf key whose value differs.")
          Field("removed", at: \.removed).description(
            "The dotted key path of each key that the change removed.")
          Field("level", at: \.level).description("The level that changed.")
          Field("cwd", at: \.cwd)
            .description("The working directory of a session level, or null for the user level.")
          Field("keyPath", at: \.keyPath)
            .description(
              "The changed key path, or null when the file of the level changed. Read it again.")
        }
        .description("One change of the settings.")
        Type(SettingsGraphProblem.self, as: "SettingsProblem") {
          Field("id", at: \.id)
            .description(
              "The id of the problem: the path of the file of the level, then the key path of the "
                + "entry of a changed address.")
          Field("level", at: \.level).description("The level whose file has the error.")
          Field("cwd", at: \.cwd)
            .description("The working directory of a session level, or null for the user level.")
          Field("path", at: \.path).description("The path of the config.yaml of the level.")
          Field("line", at: \.line)
            .description("The 1-based line of the error, or null when the error has no line.")
          Field("message", at: \.message)
            .description(
              "The reason of the error, or the text of a changed address. It holds no text of the "
                + "file.")
          Field("secretAddress", at: \.secretAddress)
            .description(
              "The entry whose address is not the address that a person recorded, or null for a load "
                + "error.")
        }
        .description(
          "The load error of one level: its file changed and does not read, render or parse. The "
            + "settings of the level stay the last good values until a good write. Or an entry of the "
            + "level whose address is not the address that a person recorded: it gets no secret.")
        GraphQLPage.objectType(of: SettingsGraphProblem.self, itemType: "SettingsProblem")
        Enum(SettingsGraphSecretAddressKind.self, as: "SecretAddressKind") {
          Value(.mcpServer).description("A server of tools.mcp.")
          Value(.webAPIKey).description("A key of tools.web.apiKeys.")
          Value(.cluster).description("The cluster section.")
        }
        .description("The kind of an entry whose secret is tied to its address.")
        Type(SettingsGraphSecretAddress.self, as: "SecretAddressProblem") {
          Field("keyPath", at: \.keyPath)
            .description("The dotted key path of the entry, for example tools.mcp.github or cluster.")
          Field("kind", at: \.kind).description("The kind of the entry.")
          Field("name", at: \.name).description("The name of the entry that a person reads.")
          Field("address", at: \.address)
            .description("The text of the address of the entry now, as a person reads it.")
          Field("hosts", at: \.hosts)
            .description(
              "The hosts of the cluster section now, as the file has them, or null for another kind "
                + "and for a section with no hosts key. A person who writes them again to "
                + "cluster.hosts at the USER level confirms the address.")
        }
        .description(
          "An entry whose address now is not the address that a person recorded. It gets no secret: "
            + "an MCP server does not connect, a web API key is not set, and the cluster is off. It "
            + "holds no secret value.")
        Input(SettingsGraphUpdateInput.self, as: "UpdateSettingInput") {
          InputField("id", at: \.id).description(Self.idDescription)
          InputField("value", at: \.value)
            .description(
              "The new value. A secret key takes only a keychain:<name> reference. A whole number is an "
                + "integer. Null is refused with NULL_VALUE: to remove the key, call clearSetting.")
          InputField("level", at: \.level).description(Self.updateLevelDescription)
          InputField("cwd", at: \.cwd).description(Self.cwdDescription)
        }
        .description("The key, the new value and the level of an updateSetting mutation.")
        Input(SettingsGraphClearInput.self, as: "ClearSettingInput") {
          InputField("id", at: \.id).description(Self.idDescription)
          InputField("level", at: \.level).description(Self.levelDescription)
          InputField("cwd", at: \.cwd).description(Self.cwdDescription)
        }
        .description("The key and the level of a clearSetting mutation.")
        Input(SettingsGraphSetReasoningEffortInput.self, as: "SetReasoningEffortInput") {
          InputField("level", at: \.level)
            .description("The new level: one of the levels of the reasoningEffort query.")
        }
        .description("The new level of a setReasoningEffort mutation.")
        Type(SettingsGraphReasoningEffort.self, as: "ReasoningEffort") {
          Field("level", at: \.level)
            .description("The level of this session, or null when the model of the session has no levels.")
          Field("levels", at: \.levels)
            .description(
              "The levels that this session can take, in the order of the model: setReasoningEffort takes one "
                + "of them. Empty when the model has no levels.")
          Field("defaultLevel", at: \.defaultLevel)
            .description("The default level of the model, or null when the model has no levels.")
        }
        .description(
          "The reasoning effort of this session: how much the model reasons before it answers. Only the "
            + "settings tool of a session reads and sets it.")
      }
      .addQuery {
        Field("sections", at: SettingsGraphResolver.sections)
          .description("The sections of the settings: the first key of each key path.")
        Field("setting", at: SettingsGraphResolver.setting) {
          Argument("id", at: \.id).description(Self.idDescription)
          Argument("cwd", at: \.cwd).description(Self.cwdDescription)
        }
        .description(
          "The merged value of one key for a session, or of the USER level when no cwd applies, or null "
            + "when no layer has the key.")
        Field("problems", at: SettingsGraphResolver.problems) {
          Argument("cwd", at: \.cwd).description(Self.cwdDescription)
          Argument(GraphQLPage.firstArgument, at: \.first).defaultValue(ListPaging.defaultSize)
            .description(ListPaging.firstText)
          Argument(GraphQLPage.afterArgument, at: \.after).description(ListPaging.afterText)
        }
        .description(
          "The load error of each level whose file changed and does not read, render or parse: USER, "
            + "and SESSION when a cwd applies, then each entry whose address is not the address that "
            + "a person recorded. Empty when each file is good and each address is recorded. A change "
            + "with no keyPath comes when an error starts, changes or clears.")
        Field("cursor", at: SettingsGraphResolver.cursor) {
          Argument("cwd", at: \.cwd)
            .description(
              "The working directory whose session level the read starts to watch, thus an outside "
                + "write of its file after the read is in the changes after the cursor. "
                + Self.cwdDescription)
        }
        .description(
          "The cursor of the newest change of the settings. Read the state, read this cursor, then "
            + "subscribe to changes(after:) with it for each change after the read.")
        Field("reasoningEffort", at: SettingsGraphResolver.reasoningEffort)
          .description(
            "The reasoning effort level of this session and the levels of its model. Only the settings tool "
              + "of a session reads it; a call of the endpoint gives NO_SESSION.")
      }
      .addMutation {
        Field("updateSetting", at: SettingsGraphResolver.updateSetting) {
          Argument("input", at: \.input).description("The key, the new value and the level.")
        }
        .description("Sets the value of one key on one level. \(Self.resultDescription)")
        Field("clearSetting", at: SettingsGraphResolver.clearSetting) {
          Argument("input", at: \.input).description("The key and the level.")
        }
        .description(
          "Removes one key from one level. The value of a lower level applies again. "
            + Self.resultDescription)
        Field("setReasoningEffort", at: SettingsGraphResolver.setReasoningEffort) {
          Argument("input", at: \.input).description("The new level.")
        }
        .description(
          "Sets the reasoning effort level of this session. It applies from the next turn. Only the settings "
            + "tool of a session sets it; a call of the endpoint gives NO_SESSION. A level that is not a level "
            + "of the model gives UNKNOWN_EFFORT.")
      }
      .addSubscription {
        SubscriptionField(
          "changes", at: SettingsEngine.LoggedEntry.graphQLChange,
          atSub: SettingsGraphResolver.changes
        ) {
          Argument("after", at: \.after)
            .description(
              "The cursor to resume after: the cursor query or the cursor of a change. Null for the "
                + "new changes only. A cursor far behind gives the newest change of each key. A cursor "
                + "of another run of the agent, or a cursor after the newest change, ends the "
                + "subscription with RESYNC_REQUIRED: read the state and the cursor again, then "
                + "subscribe again.")
          Argument("cwd", at: \.cwd)
            .description(
              "The working directory whose session level to watch, or null for the changes of USER only."
            )
        }
        .description(
          "Each change of the settings after a cursor, from a mutation or from a change of a file. With no "
            + "cwd, only the changes of USER.")
      }
      .build()
  }
}

// MARK: - JSON values

extension YAMLValue {
  /// Makes a settings value of a GraphQL `JSON` value. A whole number is an
  /// integer, also when its storage type is `Double`.
  ///
  /// - Parameter map: The GraphQL value.
  init(graphQLMap map: Map) {
    switch map {
    case .undefined, .null:
      self = .null
    case .bool(let flag):
      self = .bool(flag)
    case .number(let number):
      self = Self(graphQLNumber: number)
    case .string(let text):
      self = .string(text)
    case .array(let items):
      self = .array(items.map(YAMLValue.init(graphQLMap:)))
    case .dictionary(let fields):
      self = .dictionary(
        Dictionary(uniqueKeysWithValues: fields.map { ($0.key, YAMLValue(graphQLMap: $0.value)) }))
    }
  }

  /// Makes a settings value of a GraphQL number.
  ///
  /// `Map.init(from:)` of the GraphQL package decodes each JSON number as a
  /// `Double`, also a variable of the GraphQL tunnel and the value of an
  /// input object. Thus a `Double` with no fraction, in the range of `Int`,
  /// becomes an integer: a key of type `Int` takes it, and a key of type
  /// `Double` decodes it too. A number with a fraction stays a `Double`,
  /// and the check of a key of type `Int` refuses it.
  ///
  /// - Parameter number: The number.
  private init(graphQLNumber number: Number) {
    switch number.storageType {
    case .bool:
      self = .bool(number.boolValue)
    case .int:
      self = .int(number.intValue)
    case .double, .unknown:
      let double = number.doubleValue
      self = Int(exactly: double).map(YAMLValue.int) ?? .double(double)
    }
  }

  /// This value as a GraphQL `JSON` value, with the keys of each mapping in
  /// sorted order.
  var graphQLMap: Map {
    switch self {
    case .string(let text):
      .string(text)
    case .int(let number):
      .number(Number(number))
    case .double(let number):
      .number(Number(number))
    case .bool(let flag):
      .bool(flag)
    case .null:
      .null
    case .array(let items):
      .array(items.map(\.graphQLMap))
    case .dictionary(let keys):
      .dictionary(
        OrderedDictionary(
          uniqueKeysWithValues: keys.sorted { $0.key < $1.key }.map {
            ($0.key, $0.value.graphQLMap)
          }))
    }
  }
}

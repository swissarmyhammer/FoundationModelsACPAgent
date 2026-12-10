import Foundation
import FoundationModelsExtras

/// One merged setting as the `settings` engine gives it: the value that a
/// read can show, the layer that set it, and its secret keys.
struct SettingsReading: Equatable, Sendable {
  /// One secret key inside the value, with no secret value.
  struct Secret: Equatable, Sendable {
    /// The dotted key path of the secret key from the root.
    let keyPath: String

    /// The reference name of the `keychain:<name>` reference, or `nil`
    /// when the file holds a literal, which the reading does not show.
    let reference: String?

    /// `true` when the secret store has an item for ``reference``.
    /// Always `false` for a literal. `nil` only in a reading after a
    /// change (``SettingsEngine/settingAfterChange(at:cwd:)``) when the
    /// secret store cannot tell if it has the item: the value is then
    /// unknown.
    let hasValue: Bool?
  }

  /// The key path of the setting.
  let keyPath: [String]

  /// The merged value, with each literal secret replaced by
  /// ``ConfiguredSecret/redactedForm``.
  let value: YAMLValue

  /// The layer that set the value.
  let level: ConfigurationLayerName

  /// Each secret key inside the value.
  let secrets: [Secret]

  /// `true` when the reading knows each part: each secret has a known
  /// ``Secret/hasValue``.
  var isComplete: Bool {
    !secrets.contains { secret in secret.hasValue == nil }
  }
}

/// The one engine of the agent settings under the `settings` GraphQL
/// endpoint and ``SettingsTool`` (ACPA-17, D100, D75), over a
/// ``SettingsStore``.
///
/// The engine adds the rules of the endpoint to the store: a key path starts
/// with a section of ``AgentConfiguration``, a working directory is an
/// absolute path, a secret key takes only a `keychain:<name>` reference
/// (``SettingsSecretKeys``), and a read shows no secret value. It gives each
/// known store error as a ``SettingsGraphError``.
///
/// The device settings of a host (the Sharing switch, the login item, the
/// TCC grants) are not in ``AgentConfiguration``, thus they are not in the
/// engine.
struct SettingsEngine: Sendable {
  /// The top-level keys of the settings: the sections of
  /// ``AgentConfiguration``.
  static let sections = AgentConfiguration.CodingKeys.allCases.map(\.stringValue)

  /// The store of the settings.
  let store: SettingsStore

  /// Tells if the call runs in a child agent run. A child run cannot
  /// select the profile, cannot change the marketplace list, and cannot add,
  /// change or remove template syntax in a settings file (D193). A test gives
  /// its own answer.
  var isChildRun: @Sendable () -> Bool = ChildAgentRun.isCurrent

  // MARK: - Reads

  /// Reads the merged value of one key for a session, or of the user level
  /// only, and the layer that set it.
  ///
  /// - Parameters:
  ///   - keyPath: The key path. Its first key is a section.
  ///   - cwd: The absolute path of the working directory of the session, or
  ///     `nil` for the user level over the builtin layers, with no session
  ///     level.
  /// - Returns: The reading, or `nil` when no layer and no builtin default
  ///   has the key.
  /// - Throws: ``SettingsGraphError`` for a call that the engine refuses,
  ///   or for a secret that the secret store cannot read; what the store
  ///   throws for a file that it cannot read.
  func setting(at keyPath: [String], cwd: String?) async throws -> SettingsReading? {
    try await reading(at: keyPath, cwd: cwd, secretOf: secret(of:))
  }

  /// Reads the merged value of one key after a change that the store saved,
  /// for the result of a mutation.
  ///
  /// The change is saved before this read, thus a secret that the secret
  /// store cannot read does not make the read fail: its
  /// ``SettingsReading/Secret/hasValue`` is `nil` (unknown), and the engine
  /// writes a log record with the key path and the case of the error. A
  /// failure of the read of a level file still throws, because then no part
  /// of the reading is known.
  ///
  /// - Parameters:
  ///   - keyPath: The key path. Its first key is a section.
  ///   - cwd: The absolute path of the working directory of the session, or
  ///     `nil` for the user level only, as ``setting(at:cwd:)`` reads it.
  /// - Returns: The reading, or `nil` when no layer and no builtin default
  ///   has the key.
  /// - Throws: ``SettingsGraphError`` for a call that the engine refuses;
  ///   what the store throws for a file that it cannot read.
  func settingAfterChange(at keyPath: [String], cwd: String?) async throws -> SettingsReading? {
    try await reading(at: keyPath, cwd: cwd, secretOf: secretAfterChange(of:))
  }

  /// Reads the load error of each level of a session, or of the user level
  /// only: the error of a level file that did not read, render or parse
  /// after an outside write (``SettingsStore/loadErrors(cwd:)``).
  ///
  /// - Parameter cwd: The absolute path of the working directory of the
  ///   session, or `nil` for the user level only.
  /// - Returns: The load errors, the user level first.
  /// - Throws: ``SettingsGraphError`` for a working directory that is not
  ///   absolute, or for a level that the store cannot read.
  func problems(cwd: String?) async throws -> [SettingsLoadError] {
    let directory = try cwd.map(Self.workingDirectory)
    return try await SettingsGraphError.withCodedErrors {
      try await store.loadErrors(cwd: directory)
    }
  }

  /// Reads each entry of the levels of a session, or of the user level
  /// only, whose address is not the recorded address
  /// (``SettingsStore/secretAddressProblems(cwd:)``).
  ///
  /// - Parameter cwd: The absolute path of the working directory of the
  ///   session, or `nil` for the user level only.
  /// - Returns: The changed entries.
  /// - Throws: ``SettingsGraphError`` for a working directory that is not
  ///   absolute, or for a level that the store cannot read.
  func secretAddressProblems(cwd: String?) async throws -> [SecretAddressProblem] {
    let directory = try cwd.map(Self.workingDirectory)
    return try await SettingsGraphError.withCodedErrors {
      try await store.secretAddressProblems(cwd: directory)
    }
  }

  /// Writes the log record of a read after a saved change that did not
  /// complete. The record holds the dotted key path and the case of the
  /// error, never a value, because a value can be a secret.
  ///
  /// - Parameters:
  ///   - keyPath: The dotted key path that the read could not read.
  ///   - error: The error of the read.
  static func logIncompleteReadAfterChange(of keyPath: String, error: any Error) {
    var metadata = ACPAgentTelemetry.errorMetadata(error)
    metadata[ACPAgentTelemetry.LogMetadataKey.configSection] = "\(keyPath)"
    metadata[ACPAgentTelemetry.LogMetadataKey.errorCase] =
      "\(ACPAgentTelemetry.errorCaseName(of: error))"
    ACPAgentTelemetry.logger(.configuration).warning(
      "A settings change is saved, but the read of the setting after the change did not complete.",
      metadata: metadata)
  }

  /// Reads the merged value of one key, and gives each secret key inside
  /// it through `secretOf`.
  ///
  /// - Parameters:
  ///   - keyPath: The key path. Its first key is a section.
  ///   - cwd: The absolute path of the working directory of the session, or
  ///     `nil` for the user level only.
  ///   - secretOf: Gives the secret of one secret key.
  /// - Returns: The reading, or `nil` when no layer and no builtin default
  ///   has the key.
  /// - Throws: ``SettingsGraphError`` for a call that the engine refuses;
  ///   what `secretOf` throws; what the store throws for a file that it
  ///   cannot read.
  private func reading(
    at keyPath: [String], cwd: String?,
    secretOf: (SettingsSecretKeys.Slot) throws -> SettingsReading.Secret
  ) async throws -> SettingsReading? {
    let directory = try Self.checkedWorkingDirectory(cwd, keyPath: keyPath)
    let merged = try await SettingsGraphError.withCodedErrors {
      try await store.value(at: keyPath, cwd: directory)
    }
    guard let merged else {
      return nil
    }
    return SettingsReading(
      keyPath: keyPath,
      value: SettingsSecretKeys.redacted(merged.value, at: keyPath),
      level: merged.level,
      secrets: try SettingsSecretKeys.slots(in: merged.value, at: keyPath).map(secretOf))
  }

  /// Gives the secret of one secret key, with no value.
  ///
  /// - Parameter slot: The secret key.
  /// - Returns: The secret.
  /// - Throws: ``SettingsGraphError/unreadableSecret(reference:)`` when the
  ///   secret store cannot read its item.
  private func secret(of slot: SettingsSecretKeys.Slot) throws -> SettingsReading.Secret {
    guard let reference = slot.referenceName else {
      return SettingsReading.Secret(keyPath: slot.keyPath, reference: nil, hasValue: false)
    }
    let item: String?
    do {
      item = try store.secretStore.value(forReference: reference)
    } catch {
      throw SettingsGraphError.unreadableSecret(reference: reference)
    }
    return SettingsReading.Secret(
      keyPath: slot.keyPath, reference: reference, hasValue: item != nil)
  }

  /// Gives the secret of one secret key in a read after a saved change.
  ///
  /// - Parameter slot: The secret key.
  /// - Returns: The secret, as ``secret(of:)`` gives it. When the secret
  ///   store cannot read the item, the secret has its reference and a `nil`
  ///   ``SettingsReading/Secret/hasValue``, and the engine writes a log
  ///   record.
  private func secretAfterChange(of slot: SettingsSecretKeys.Slot) -> SettingsReading.Secret {
    do {
      return try secret(of: slot)
    } catch {
      Self.logIncompleteReadAfterChange(of: slot.keyPath, error: error)
      return SettingsReading.Secret(
        keyPath: slot.keyPath, reference: slot.referenceName, hasValue: nil)
    }
  }

  // MARK: - Writes

  /// Sets the value of one key on one level.
  ///
  /// - Parameters:
  ///   - value: The new value. Each secret key inside it is a
  ///     `keychain:<name>` reference.
  ///   - keyPath: The key path. Its first key is a section.
  ///   - level: The level that gets the value.
  ///   - cwd: The absolute path of the working directory of the session,
  ///     which names the session level, or `nil`. The user level needs no
  ///     working directory.
  /// - Throws: ``SettingsGraphError`` for a call that the engine or the
  ///   store refuses, for example
  ///   ``SettingsGraphError/missingWorkingDirectory`` for the session level
  ///   with no `cwd`, or ``SettingsGraphError/mcpTrashWrite(keyPath:)`` for
  ///   a change of the Trash of the MCP servers; what the store throws for a
  ///   file error.
  func set(_ value: YAMLValue, at keyPath: [String], level: SettingsGraphLevel, cwd: String?)
    async throws
  {
    let storeLevel = try Self.checkedLevel(level, cwd: cwd, keyPath: keyPath)
    try refuseChildRunProfileChange(at: keyPath)
    try Self.refuseMCPTrashChange(at: keyPath, writing: value)
    try SettingsSecretKeys.requireReferences(in: value, at: keyPath)
    try await SettingsGraphError.withCodedErrors {
      try await store.set(value, at: keyPath, level: storeLevel, byChildRun: isChildRun())
    }
  }

  /// Removes one key from one level. The value of a lower level then
  /// applies again.
  ///
  /// - Parameters:
  ///   - keyPath: The key path. Its first key is a section.
  ///   - level: The level that loses the key.
  ///   - cwd: The absolute path of the working directory of the session,
  ///     which names the session level, or `nil`. The user level needs no
  ///     working directory.
  /// - Throws: What ``set(_:at:level:cwd:)`` throws.
  func clear(at keyPath: [String], level: SettingsGraphLevel, cwd: String?) async throws {
    let storeLevel = try Self.checkedLevel(level, cwd: cwd, keyPath: keyPath)
    try refuseChildRunProfileChange(at: keyPath)
    try await SettingsGraphError.withCodedErrors {
      if try await store.storedValue(at: SettingsMCPServerStorage.trashKeyPath, level: storeLevel)
        != nil
      {
        try Self.refuseMCPTrashChange(at: keyPath, writing: nil)
      }
      try await store.clear(at: keyPath, level: storeLevel, byChildRun: isChildRun())
    }
  }

  /// Refuses a change that writes the Trash of the MCP servers,
  /// `tools.mcpTrash`, for each caller (card ^m9df7c5): a change at the key
  /// path of the Trash or inside it, a set of a parent key whose value holds
  /// the Trash, and a clear of a parent key. The MCP server registry writes
  /// the Trash through the store, and moves each secret with its server; a
  /// record that the settings plant could carry the item of another entry.
  ///
  /// - Parameters:
  ///   - keyPath: The key path of the change.
  ///   - value: The value of a set, or `nil` for a clear of a level that
  ///     holds the Trash.
  /// - Throws: ``SettingsGraphError/mcpTrashWrite(keyPath:)``.
  private static func refuseMCPTrashChange(at keyPath: [String], writing value: YAMLValue?) throws
  {
    let trashKeyPath = SettingsMCPServerStorage.trashKeyPath
    let writesTrash: Bool
    if keyPath.starts(with: trashKeyPath) {
      writesTrash = true
    } else if trashKeyPath.starts(with: keyPath) {
      writesTrash = value.map { $0.value(at: Array(trashKeyPath.dropFirst(keyPath.count))) != nil }
        ?? true
    } else {
      writesTrash = false
    }
    if writesTrash {
      throw SettingsGraphError.mcpTrashWrite(
        keyPath: keyPath.joined(separator: LoadedConfiguration.keyPathSeparator))
    }
  }

  /// Refuses a change of `profile` from a child agent run (D193). The
  /// selected profile is configuration of the user, as the marketplaces
  /// are. A read still works.
  ///
  /// - Parameter keyPath: The key path of the change.
  /// - Throws: ``SettingsGraphError/childRunProfile`` for a change of
  ///   `profile` in a child run.
  private func refuseChildRunProfileChange(at keyPath: [String]) throws {
    if keyPath.first == AgentConfiguration.CodingKeys.profile.stringValue, isChildRun() {
      throw SettingsGraphError.childRunProfile
    }
  }

  // MARK: - Changes

  /// One entry of the change log of the store, as `changes(after:)` gives
  /// it.
  typealias LoggedEntry = KeyedChangeLogEntry<SettingsLoggedChange, SettingsChangeKey>

  /// Gives the cursor of the newest change of the store, for the `cursor`
  /// query of rule 9.
  ///
  /// An outside write of a level file after the read is in the changes
  /// after the cursor. The read watches the user level. It reads the session
  /// level of `cwd` too, but it does not follow it (card `^dbhyex5`): a
  /// query has no end to release a follower at. The store keeps the tree
  /// that it saw, and the read of ``changes(after:cwd:)``, which follows the
  /// level, logs the difference (card `^e72v174`). The cursor comes before
  /// the read of the levels, thus a difference that this read logs is after
  /// the cursor too.
  ///
  /// - Parameter cwd: The absolute path of the working directory of the
  ///   session to read, or `nil` for the user level only.
  /// - Returns: The opaque cursor.
  /// - Throws: ``SettingsGraphError`` for a working directory that is not
  ///   absolute, or for a level that the store cannot read.
  func cursor(cwd: String?) async throws -> String {
    let directory = try cwd.map(Self.workingDirectory)
    let cursor = try await store.changeCursor()
    try await SettingsGraphError.withCodedErrors {
      _ = try await store.loadErrors(cwd: directory)
    }
    return cursor
  }

  /// Starts a stream of each change of the settings after a cursor, from
  /// the change log of the store (``SettingsStore/loggedChanges(after:where:)``).
  ///
  /// The stream watches the user level and, when `cwd` is given, the
  /// session level of `cwd`, thus an outside write of one of their files
  /// sends a change. With `cwd`, it gives each change of each level. With
  /// no `cwd`, it gives only the changes of the user level, because a
  /// client with no working directory reads the user level only. A reader
  /// that is far behind gets the newest change of each key. A cursor of
  /// another run or after the newest change ends the stream with
  /// `RESYNC_REQUIRED`.
  ///
  /// The stream follows the session level of `cwd` for its lifetime
  /// (``SettingsStore/startWatching(cwd:)``), and releases it at its end
  /// (``SettingsStore/release(cwd:)``).
  ///
  /// ``SettingsStore/stopWatching()`` stops the watch of the store, for
  /// example when one connection of the agent closes. The subscription of a
  /// client of a different connection must not end then. Thus, when the
  /// stop ends the ``SettingsStore/changes()`` stream that this stream
  /// holds, this stream takes a new one and reads its levels again with
  /// ``SettingsStore/resumeWatching(cwd:)``, which logs one change with no
  /// key path for each level that the stop forgot. This stream ends when
  /// its reader stops to read it, with `RESYNC_REQUIRED`, or with an error
  /// when the store cannot read a level again.
  ///
  /// - Parameters:
  ///   - cursor: The cursor to resume after, or `nil` for the new changes
  ///     only.
  ///   - cwd: The absolute path of the working directory of the session to
  ///     watch, or `nil` for the user level only.
  /// - Returns: The stream of the entries of the change log.
  /// - Throws: ``SettingsGraphError`` for a working directory that is not
  ///   absolute, or for a level that the store cannot read.
  func changes(after cursor: String?, cwd: String?) async throws -> AsyncThrowingStream<
    LoggedEntry, Error
  > {
    let directory = try cwd.map(Self.workingDirectory)
    let stops = store.changes()
    do {
      try await SettingsGraphError.withCodedErrors {
        try await store.startWatching(cwd: directory)
      }
    } catch {
      if let directory {
        await store.release(cwd: directory)
      }
      throw error
    }
    let logged = await store.loggedChanges(after: cursor) { key in
      directory != nil || key.level == .user
    }
    let (stream, continuation) = AsyncThrowingStream.makeStream(of: LoggedEntry.self)
    let relay = Task {
      await Self.relay(logged, to: continuation)
    }
    let keeper = Task { [store] in
      await Self.keepWatching(after: stops, of: store, cwd: directory, failing: continuation)
    }
    continuation.onTermination = { [store] _ in
      relay.cancel()
      keeper.cancel()
      if let directory {
        Task { await store.release(cwd: directory) }
      }
    }
    return stream
  }

  /// Gives each entry of the change log to a continuation, and ends the
  /// continuation as the log ends its stream, for example with
  /// `RESYNC_REQUIRED`. Ends when the task is cancelled.
  ///
  /// - Parameters:
  ///   - logged: The stream of the change log.
  ///   - continuation: The continuation of the stream of the subscriber.
  private static func relay(
    _ logged: KeyedChangeLog<SettingsLoggedChange, SettingsChangeKey>.Changes,
    to continuation: AsyncThrowingStream<LoggedEntry, Error>.Continuation
  ) async {
    do {
      for try await entry in logged {
        continuation.yield(entry)
      }
      continuation.finish()
    } catch {
      continuation.finish(throwing: error)
    }
  }

  /// Reads the levels of a subscriber again each time that a stop of the
  /// store ends the ``SettingsStore/changes()`` stream that it holds. Ends
  /// when the task is cancelled.
  ///
  /// - Parameters:
  ///   - first: The first ``SettingsStore/changes()`` stream, which only
  ///     tells of a stop when it ends.
  ///   - store: The store.
  ///   - cwd: The working directory of the session level to watch, or `nil`
  ///     for the user level only.
  ///   - continuation: The continuation of the stream of the subscriber,
  ///     which ends with the error when the store cannot read a level
  ///     again.
  private static func keepWatching(
    after first: AsyncStream<SettingsChange>, of store: SettingsStore, cwd: URL?,
    failing continuation: AsyncThrowingStream<LoggedEntry, Error>.Continuation
  ) async {
    var stops = first
    while !Task.isCancelled {
      for await _ in stops {}
      guard !Task.isCancelled else {
        return
      }
      stops = store.changes()
      do {
        try await SettingsGraphError.withCodedErrors {
          try await store.resumeWatching(cwd: cwd)
        }
      } catch {
        ACPAgentTelemetry.logger(.configuration).warning(
          "The settings store stopped, and a settings subscription could not read its levels again.",
          metadata: ACPAgentTelemetry.errorMetadata(error))
        continuation.finish(throwing: error)
        return
      }
    }
  }

  // MARK: - Checks

  /// Checks the working directory and the key path of one call.
  ///
  /// - Parameters:
  ///   - cwd: The path of the working directory that the call gave, or
  ///     `nil` when the call gave none.
  ///   - keyPath: The key path that the call gave.
  /// - Returns: The directory URL of `cwd`, as ``workingDirectory(_:)``
  ///   gives it, or `nil` when `cwd` is `nil`.
  /// - Throws: What ``workingDirectory(_:)`` and ``requireSection(of:)``
  ///   throw.
  private static func checkedWorkingDirectory(_ cwd: String?, keyPath: [String]) throws -> URL? {
    let directory = try cwd.map(workingDirectory)
    try requireSection(of: keyPath)
    return directory
  }

  /// Checks the working directory and the key path of one change, and
  /// gives the level of the store that the change writes.
  ///
  /// - Parameters:
  ///   - level: The level that the call names.
  ///   - cwd: The path of the working directory that the call gave, or
  ///     `nil` when the call gave none.
  ///   - keyPath: The key path that the call gave.
  /// - Returns: The level of the store.
  /// - Throws: What ``checkedWorkingDirectory(_:keyPath:)`` and
  ///   ``SettingsGraphLevel/storeLevel(cwd:)`` throw.
  private static func checkedLevel(
    _ level: SettingsGraphLevel, cwd: String?, keyPath: [String]
  ) throws -> SettingsLevel {
    try level.storeLevel(cwd: checkedWorkingDirectory(cwd, keyPath: keyPath))
  }

  /// Gives the URL of a working directory.
  ///
  /// The absolute-path rule is ``SessionSetup/isAbsolute(_:)``, the one
  /// definition of the rule. This function does not call
  /// ``SessionSetup/validatedWorkingDirectory(path:field:)``, because that
  /// function throws a ``RequestError`` of the ACP wire, and the `settings`
  /// endpoint must give a ``SettingsGraphError`` with its code.
  ///
  /// - Parameter path: The path that a call gave.
  /// - Returns: The directory URL of the path as the call gave it. The path
  ///   is not standardized: a standardized path can drop the `/private`
  ///   part of a path, and the store would then keep a second copy of the
  ///   same level under a different path.
  /// - Throws: ``SettingsGraphError/relativeWorkingDirectory(path:)`` when
  ///   the path is not absolute.
  private static func workingDirectory(_ path: String) throws -> URL {
    guard SessionSetup.isAbsolute(path) else {
      throw SettingsGraphError.relativeWorkingDirectory(path: path)
    }
    return URL(fileURLWithPath: path, isDirectory: true)
  }

  /// Checks that a key path names a key under a section of the settings.
  ///
  /// - Parameter keyPath: The key path.
  /// - Throws: ``SettingsGraphError/invalidKeyPath(detail:)`` for an empty
  ///   key path; ``SettingsGraphError/unknownSection(key:)`` when the first
  ///   key is not a section.
  private static func requireSection(of keyPath: [String]) throws {
    guard let section = keyPath.first else {
      throw SettingsGraphError.invalidKeyPath(detail: SettingsTreeError.emptyKeyPath.description)
    }
    guard sections.contains(section) else {
      throw SettingsGraphError.unknownSection(key: section)
    }
  }
}

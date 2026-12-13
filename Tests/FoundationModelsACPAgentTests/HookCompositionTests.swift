import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import FoundationModelsHooks
import FoundationModelsRouter
import Logging
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The hook composition of the agent: one `HookDispatcher` that Router sends
/// the hook events of each session to, one `SnapshotStore` that `SnapshotHook`
/// and the Multitool `snapshots` capability share, the lineage of a model-slot
/// switch, and the drain of the dispatcher when the connection ends.
///
/// The post events reach the visitors on a background queue. Thus each
/// assertion on a post event or on a snapshot comes after
/// `HookDispatcher.drain()`.
@Suite(.closesHarnesses) struct HookCompositionTests {
  // MARK: - Constants

  /// The file that the scripted tool call writes. The snapshot proof
  /// commits it first, so a rollback has content to put back.
  private static let noteFileName = "note.txt"

  /// The content of the note in the commit of the snapshot proof.
  private static let committedNoteContent = "the committed note\n"

  /// The content that the scripted tool call writes into the note.
  private static let writtenNoteContent = "the written note"

  /// The ignore rules of the git work tree of the snapshot proof. The
  /// session writes its transcripts under `<cwd>/.<name>/`. An ignored file
  /// is not in a snapshot tree, thus only the tool call changes the tree.
  private static let gitIgnoreContent = ".\(AgentClientHarness.dotfolderName)/\n"

  /// The branch of the git work tree of the snapshot proof.
  private static let branchName = "main"

  /// The marker of the prompt that writes the note.
  private static let writePromptText = "write the note now"

  /// The marker of the prompt that lists the snapshots.
  private static let listPromptText = "list the snapshots now"

  /// The label of the checkpoint count that the list snippet answers.
  private static let checkpointCountLabel = "checkpoints="

  /// The checkpoint index of the baseline: the work tree before the first
  /// checkpoint.
  private static let baselineIndex = 0

  /// The marker of the prompt that rolls back to the baseline.
  private static let rollbackPromptText = "roll back to the baseline now"

  /// The label of the rollback snapshot that the rollback snippet answers.
  private static let rolledBackLabel = "rolledback="

  /// The snippet that rolls the session of the call back to its baseline,
  /// with the model's door: it reads the id of the baseline from `list` of
  /// the `snapshots` group, gives that id to `rollback`, and answers
  /// the owner and the trigger of the rollback snapshot.
  private static let rollbackCode = """
    let rolled;
    try {
      const listed = await tools.graphql('{ snapshots { list(filter: "kind:baseline") { items { id } } } }');
      const id = JSON.stringify(listed.snapshots.list.items[0].id);
      rolled = await tools.graphql(
        'mutation { snapshots { rollback(input: { id: ' + id + ' }) { owner trigger } } }');
    } catch (error) { return String(error && error.message ? error.message : error); }
    const snapshot = rolled.snapshots.rollback;
    return "\(rolledBackLabel)" + snapshot.owner + "," + snapshot.trigger;
    """

  /// The snippet that writes the note through the files capability.
  private static var writeCode: String {
    """
    const written = await tools.files.write({ path: "\(noteFileName)", content: "\(writtenNoteContent)" });
    return written.correction ? written.correction : "written";
    """
  }

  /// The start of each list snippet: it reads the checkpoints of the session
  /// of the call through the `snapshots` group (`list`, with no baseline; the
  /// snapshots are a GraphQL group, with no list verb). In a snippet, `tools.graphql` gives
  /// the data of the response and throws the errors of a response with an
  /// error, so the snippet answers the text of that error.
  private static let listReadCode = """
    let data;
    try { data = await tools.graphql('{ snapshots { list(filter: "kind:checkpoint") { items { owner } } } }'); }
    catch (error) { return String(error && error.message ? error.message : error); }
    const items = data.snapshots.list.items;
    """

  /// The snippet that lists the snapshots and answers their count.
  private static var listCode: String {
    listReadCode + "\nreturn \"\(checkpointCountLabel)\" + items.length;"
  }

  /// The marker of the prompt that lists the owner of each snapshot.
  private static let listOwnersPromptText = "list the snapshot owners now"

  /// The label of the owners that the owners snippet answers.
  private static let ownersLabel = "owners="

  /// The snippet that lists the snapshots and answers the owner of each,
  /// newest first, separated by commas.
  private static var listOwnersCode: String {
    listReadCode + "\nreturn \"\(ownersLabel)\" + items.map((item) => item.owner).join(\",\");"
  }

  // MARK: - The hooks folder of the home

  /// With no `XDG_DATA_HOME`, or with a relative one, the hooks folder of
  /// the XDG home is `~/.local/share/<name>/hooks`, as the XDG Base
  /// Directory specification tells. `AgentHomeTests` covers an absolute
  /// `XDG_DATA_HOME`.
  @Test(arguments: [[:], [AgentHome.dataHomeEnvironmentKey: "relative/data"]])
  func theHooksOfTheXDGHomeDefaultToTheLocalShareFolderOfTheHome(environment: [String: String])
    throws
  {
    let directory = AgentHome.makeXDG(
      name: try DotfolderName(AgentClientHarness.dotfolderName), environment: environment
    ).hooksDirectory

    let home = FileManager.default.homeDirectoryForCurrentUser.path
    #expect(directory.path == "\(home)/.local/share/\(AgentClientHarness.dotfolderName)/hooks")
  }

  /// A composition with the XDG home keeps the hook data in
  /// `$XDG_DATA_HOME/<name>/hooks`, the folder that the CLI always used.
  @Test
  func aCompositionWithTheXDGHomeKeepsTheHookDataInTheDataHome() async throws {
    let dataHome = makeResolvedDirectory(label: "HookCompositionTests-compose-data")
    let environment = [
      AgentHome.configHomeEnvironmentKey: makeResolvedDirectory(
        label: "HookCompositionTests-compose-config"
      )
      .path,
      AgentHome.dataHomeEnvironmentKey: dataHome.path,
    ]
    let home = AgentHome.makeXDG(
      name: try DotfolderName(AgentClientHarness.dotfolderName), environment: environment)

    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "HookCompositionTests-compose", home: home,
      environment: environment)

    #expect(
      composed.agent.hooks.dispatcher.dataDirectory.path
        == "\(dataHome.path)/\(AgentClientHarness.dotfolderName)/hooks")
  }

  /// The agent hooks keep the snapshots in the `snapshot` folder of the
  /// data directory, and the dispatcher has the data directory and a
  /// visitor: the `SnapshotHook`.
  @Test
  func theAgentHooksKeepTheSnapshotsUnderTheDataDirectory() {
    let dataDirectory = makeResolvedDirectory(label: "HookCompositionTests-data")

    let hooks = AgentHooks(dataDirectory: dataDirectory)

    #expect(hooks.dispatcher.dataDirectory == dataDirectory)
    #expect(!hooks.dispatcher.isEmpty)
    #expect(
      AgentHooks.snapshotDirectory(in: dataDirectory).path == dataDirectory.path + "/snapshot")
  }

  /// Two agents of one process on one data directory share one snapshot
  /// store, the store of the snapshot folder in the process, so their
  /// sessions share the open keys instead of racing on a timeline.
  @Test
  func twoAgentHooksOnOneDataDirectoryShareOneSnapshotStore() {
    let dataDirectory = makeResolvedDirectory(label: "HookCompositionTests-shared-store")

    let first = AgentHooks(dataDirectory: dataDirectory)
    let second = AgentHooks(dataDirectory: dataDirectory)

    #expect(first.snapshotStore === second.snapshotStore)
    #expect(
      first.snapshotStore
        === SnapshotStore.shared(directory: AgentHooks.snapshotDirectory(in: dataDirectory)))
  }

  // MARK: - The events of a session

  /// A new session with one prompt, whose tool call writes a file, and a
  /// close: a visitor that the host registers gets each event of the
  /// session, in order, and each event has the key of the working directory
  /// of the session as its key.
  @Test
  func aNewSessionSendsEachHookEventWithTheKeyOfItsWorkingDirectory() async throws {
    let recorder = RecordingHookVisitor()
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(
        script: try ScriptedPromptFixture.makeToolPromptScript(code: Self.writeCode)),
      label: "HookCompositionTests-events", hookVisitors: [recorder])
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.writePromptText, count: 1)
    await fixture.close()
    await fixture.harness.agent.hooks.dispatcher.drain()

    let events = recorder.events.value
    #expect(
      RecordedHookEvent.firstOccurrences(of: events.map(\.kind)) == [
        .sessionStart(.new), .prePrompt, .preToolUse, .preToolResult, .postToolUse, .postPrompt,
        .sessionEnd,
      ])
    #expect(events.allSatisfy { $0.session.sessionKey == AgentHome.projectKey(of: fixture.cwd) })
  }

  /// A model-slot switch restores the session in the same lineage: its
  /// `SessionStart` has the key of the session it restores, the key of the
  /// working directory, and the origin `resumed`.
  @Test
  func aModelSlotSwitchRestartsTheSessionWithTheSameKey() async throws {
    let recorder = RecordingHookVisitor()
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta("an answer"), .endPass], label: "HookCompositionTests-switch",
      hookVisitors: [recorder])

    try await fixture.switchModelSlot(drainingHooks: true)

    let starts = recorder.events.value.filter(\.isSessionStart)
    #expect(starts.map(\.kind) == [.sessionStart(.new), .sessionStart(.resumed)])
    #expect(starts.allSatisfy { $0.session.sessionKey == AgentHome.projectKey(of: fixture.cwd) })
    await fixture.close()
  }

  /// A resume restores the recorded session: a visitor that the host
  /// registers after the agent is made gets `SessionStart(.resumed)`, with
  /// the key of the working directory as its key, and the snapshot
  /// endpoints map the resumed session to that key, so it shares the one
  /// timeline of its folder.
  @Test
  func aResumedSessionStartsWithTheOriginResumedAndTheKeyOfItsWorkingDirectory() async throws {
    let resume = try await ResumeSessionFixture.make(label: "HookCompositionTests-resume")
    try await resume.runPrompt("one prompt before the resume")
    _ = try await resume.fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: resume.fixture.sessionId))
    let recorder = RecordingHookVisitor()
    await resume.fixture.harness.agent.registerHookVisitors([recorder])

    _ = try await resume.fixture.harness.connection.resumeSession(resume.makeResumeRequest())
    await resume.fixture.harness.agent.hooks.dispatcher.drain()

    let starts = recorder.events.value.filter(\.isSessionStart)
    #expect(starts.map(\.kind) == [.sessionStart(.resumed)])
    let cwdKey = AgentHome.projectKey(of: resume.fixture.cwd)
    #expect(starts.allSatisfy { $0.session.sessionKey == cwdKey })
    #expect(SnapshotSessionKeys.shared.sessionKey(of: resume.fixture.sessionId.rawValue) == cwdKey)
    await resume.fixture.close()
  }

  // MARK: - The snapshots

  /// In a git work tree, a tool call that writes a file makes one
  /// checkpoint, which `list` of the `snapshots` group gives the session,
  /// and a rollback of the model to the baseline puts the committed content
  /// of the file back.
  @Test
  func aToolCallThatWritesAFileMakesOneCheckpointThatARollbackRestores() async throws {
    let fixture = try await Self.makeSnapshotFixture(
      loader: makeHookLayeredModelLoader(script: try Self.makeSnapshotScript()),
      label: "HookCompositionTests-snapshots")
    let note = fixture.cwd.appendingPathComponent(Self.noteFileName, isDirectory: false)

    _ = try await Self.runTurn(Self.writePromptText, in: fixture)
    #expect(try String(contentsOf: note, encoding: .utf8) == Self.writtenNoteContent)
    let listed = try await Self.runTurn(Self.listPromptText, in: fixture)
    #expect(listed.toolCallText.contains("\(Self.checkpointCountLabel)1"))
    let rolledBack = try await Self.runTurn(Self.rollbackPromptText, in: fixture)
    #expect(rolledBack.toolCallText.contains(Self.rolledBackAnswer(by: fixture.sessionId)))
    #expect(try String(contentsOf: note, encoding: .utf8) == Self.committedNoteContent)
    await fixture.close()
  }

  /// The text that the rollback snippet answers for a rollback of
  /// `sessionId`: the owner and the trigger of the rollback snapshot.
  ///
  /// - Parameter sessionId: The session that rolls back.
  /// - Returns: The text.
  private static func rolledBackAnswer(by sessionId: SessionId) -> String {
    "\(rolledBackLabel)\(sessionId.rawValue),\(rollbackTrigger)"
  }

  /// The script of the snapshot proof: each of the four prompts runs its
  /// own snippet, and each other pass plays no output.
  ///
  /// - Returns: The script.
  /// - Throws: The arguments-encoding error.
  private static func makeSnapshotScript() throws -> [ScriptedPassStep] {
    let plays = [
      (writePromptText, writeCode), (listPromptText, listCode),
      (listOwnersPromptText, listOwnersCode), (rollbackPromptText, rollbackCode),
    ]
    return try plays.map { marker, code in
      .onPrompt(
        containing: marker, play: try ScriptedPromptFixture.makeToolPromptScript(code: code))
    } + [.endPass]
  }

  /// One turn of a snapshot proof: what the client got for one prompt.
  private struct SnapshotTurn {
    /// The stop reason of the idle update of the turn, or `nil` when the
    /// turn sent no idle update.
    let stopReason: StopReason?

    /// The text of the tool call updates of the turn.
    let toolCallText: String
  }

  /// Runs one prompt of a snapshot proof with
  /// ``ScriptedPromptFixture/runPrompt(on:text:count:whileRunning:)``, so
  /// the snapshot of the tool call of the prompt is complete, and reads
  /// the updates of this prompt. The prompt ends when the collector holds
  /// one more idle update than before the prompt.
  ///
  /// - Parameters:
  ///   - text: The prompt text, which holds the marker of one snippet.
  ///   - fixture: The wired fixture.
  ///   - sessionId: The session that gets the prompt, or `nil` for the
  ///     session of `fixture`.
  /// - Returns: The stop reason and the tool call text of this prompt.
  /// - Throws: Whatever the wire call or the waits throw.
  private static func runTurn(
    _ text: String, in fixture: ScriptedPromptFixture, sessionId: SessionId? = nil
  ) async throws -> SnapshotTurn {
    let updatesBefore = await fixture.collector.updates
    let run = try await ScriptedPromptFixture.runPrompt(
      AgentClientHarness.makePromptRequest(sessionId: sessionId ?? fixture.sessionId, text: text),
      through: fixture.harness, count: ScriptedPromptFixture.idleCount(in: updatesBefore) + 1)
    let turnUpdates = Array(run.updates.dropFirst(updatesBefore.count))
    return SnapshotTurn(
      stopReason: ScriptedPromptFixture.idleStopReason(in: turnUpdates),
      toolCallText: SkillsLibraryTests.toolCallText(in: turnUpdates))
  }

  /// Opens one more session over the wire of `fixture`, in `workingDirectory`.
  ///
  /// - Parameters:
  ///   - fixture: The wired fixture.
  ///   - workingDirectory: The working directory of the new session.
  /// - Returns: The id of the new session.
  /// - Throws: Whatever `session/new` throws.
  private static func openSession(on fixture: ScriptedPromptFixture, in workingDirectory: URL)
    async throws -> SessionId
  {
    let session = try await fixture.harness.client.newSession(
      NewSessionRequest(cwd: AbsolutePath(rawValue: workingDirectory.path)))
    return await MainActor.run { session.sessionId }
  }

  // MARK: - The timeline of a working directory

  /// The `snapshots` endpoint query of the owner and the trigger of each
  /// checkpoint of the timeline of one session.
  private static let checkpointOwnersQuery =
    "query Owners($sessionId: ID!) "
    + #"{ snapshots(sessionId: $sessionId, filter: "kind:checkpoint") { items { owner trigger } } }"#

  /// One checkpoint of a reply of ``checkpointOwnersQuery``.
  private struct OwnedCheckpoint: Decodable, Equatable {
    /// The session that made the checkpoint.
    let owner: String

    /// The trigger of the checkpoint, as the endpoint names it.
    let trigger: String
  }

  /// The reply of ``checkpointOwnersQuery``.
  private struct CheckpointOwnersReply: Decodable {
    /// The data of the reply.
    struct Payload: Decodable {
      /// One page of the checkpoints.
      struct Page: Decodable {
        /// The checkpoints, newest first.
        let items: [OwnedCheckpoint]
      }

      /// The page of the checkpoints.
      let snapshots: Page
    }

    /// The data of the reply.
    let data: Payload
  }

  /// Reads the owner and the trigger of each checkpoint of the timeline of
  /// `sessionId` from the `snapshots` endpoint of the agent of `fixture`.
  ///
  /// - Parameters:
  ///   - sessionId: The session whose timeline the endpoint reads.
  ///   - fixture: The wired fixture.
  /// - Returns: The checkpoints, newest first.
  /// - Throws: Whatever the endpoint or the decode throws.
  private static func ownedCheckpoints(
    of sessionId: SessionId, in fixture: ScriptedPromptFixture
  ) async throws -> [OwnedCheckpoint] {
    let reply = try await fixture.harness.agent.snapshotsEndpoint.execute(
      query: checkpointOwnersQuery, variables: ["sessionId": .string(sessionId.rawValue)],
      operationName: nil, viewer: nil)
    return try JSONDecoder().decode(CheckpointOwnersReply.self, from: Data(reply.utf8)).data
      .snapshots.items
  }

  /// Two sessions in one working directory share one timeline: the
  /// checkpoint of a tool call of session A is in the list of session B,
  /// and the rollback of session A is in the timeline of session B, with A
  /// as its owner.
  @Test
  func twoSessionsInOneWorkingDirectoryShareOneTimeline() async throws {
    let fixture = try await Self.makeSnapshotFixture(
      loader: makeHookLayeredModelLoader(script: try Self.makeSnapshotScript()),
      label: "HookCompositionTests-shared")
    let second = try await Self.openSession(on: fixture, in: fixture.cwd)

    _ = try await Self.runTurn(Self.writePromptText, in: fixture)
    let listed = try await Self.runTurn(Self.listPromptText, in: fixture, sessionId: second)
    let rolledBack = try await Self.runTurn(Self.rollbackPromptText, in: fixture)

    #expect(rolledBack.toolCallText.contains(Self.rolledBackAnswer(by: fixture.sessionId)))
    #expect(listed.toolCallText.contains("\(Self.checkpointCountLabel)1"))
    let checkpoints = try await Self.ownedCheckpoints(of: second, in: fixture)
    #expect(checkpoints.map(\.owner) == [fixture.sessionId.rawValue, fixture.sessionId.rawValue])
    #expect(checkpoints.first?.trigger == Self.rollbackTrigger)
    await fixture.close()
  }

  /// The trigger of the rollback checkpoint to the baseline in the
  /// `snapshots` endpoint.
  private static let rollbackTrigger = "rollback to \(baselineIndex)"

  /// Sessions in two working directories have two keys, and a session in a
  /// symbolic link to a working directory has the key of that directory.
  @Test
  func theKeyOfASessionIsTheKeyOfItsResolvedWorkingDirectory() async throws {
    let recorder = RecordingHookVisitor()
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta("an answer"), .endPass], label: "HookCompositionTests-two-folders",
      hookVisitors: [recorder])
    let otherFolder = makeResolvedDirectory(label: "HookCompositionTests-two-folders-other")
    let link = makeResolvedDirectory(label: "HookCompositionTests-two-folders-links")
      .appendingPathComponent("link", isDirectory: true)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.cwd)

    _ = try await Self.openSession(on: fixture, in: otherFolder)
    _ = try await Self.openSession(on: fixture, in: link)
    await fixture.harness.agent.hooks.dispatcher.drain()

    let keys = recorder.events.value.filter(\.isSessionStart).map(\.session.sessionKey)
    let folderKey = AgentHome.projectKey(of: fixture.cwd)
    #expect(keys == [folderKey, AgentHome.projectKey(of: otherFolder), folderKey])
    #expect(folderKey != AgentHome.projectKey(of: otherFolder))
    await fixture.close()
  }

  // MARK: - The timeline of a model-slot switch

  /// The `snapshots` endpoint query of the newest cursor of the change feed.
  private static let cursorQuery = "{ cursor }"

  /// The `snapshots` subscription of the changes of one session after a
  /// cursor: the session of each change and the session that made its
  /// checkpoint.
  private static let changesSubscription =
    "subscription($after: String, $sessionId: ID) { changes(after: $after, sessionId: $sessionId) "
    + "{ sessionId owner } }"

  /// One reply of the `snapshots` endpoint: its data, or its errors.
  private struct EndpointReply<Payload: Decodable>: Decodable {
    /// One error of a reply.
    struct Failure: Decodable {
      /// The message of the error.
      let message: String
    }

    /// The data of the reply, or `nil` when the call failed.
    let data: Payload?

    /// The errors of the reply, or `nil` when there is none.
    let errors: [Failure]?
  }

  /// The data of a reply of ``cursorQuery``.
  private struct CursorPayload: Decodable {
    /// The newest cursor.
    let cursor: String
  }

  /// One change of ``changesSubscription``.
  private struct SessionChange: Decodable, Equatable {
    /// The session whose timeline changed.
    let sessionId: String

    /// The session that made the checkpoint.
    let owner: String
  }

  /// The data of one reply of ``changesSubscription``.
  private struct ChangesPayload: Decodable {
    /// The change.
    let changes: SessionChange
  }

  /// Decodes one JSON reply of the `snapshots` endpoint.
  ///
  /// - Parameters:
  ///   - json: The reply.
  ///   - payload: The type of the data of the reply.
  /// - Returns: The reply.
  /// - Throws: The error of the decode.
  private static func decode<Payload: Decodable>(
    _ json: String, as payload: Payload.Type
  ) throws -> EndpointReply<Payload> {
    try JSONDecoder().decode(EndpointReply<Payload>.self, from: Data(json.utf8))
  }

  /// Subscribes to the changes of `sessionId` after the newest cursor of
  /// the `snapshots` endpoint of the agent of `fixture`.
  ///
  /// - Parameters:
  ///   - sessionId: The session whose changes the subscription gives.
  ///   - fixture: The wired fixture.
  /// - Returns: The iterator of the replies of the subscription.
  /// - Throws: Whatever the endpoint or the decode throws, or a failed
  ///   requirement when the cursor query gives no cursor.
  private static func subscribeToChanges(
    of sessionId: SessionId, in fixture: ScriptedPromptFixture
  ) async throws -> AsyncThrowingStream<String, Error>.AsyncIterator {
    let endpoint = fixture.harness.agent.snapshotsEndpoint
    let cursorReply = try await endpoint.execute(
      query: cursorQuery, variables: [:], operationName: nil, viewer: nil)
    let cursor = try #require(try decode(cursorReply, as: CursorPayload.self).data?.cursor)
    let stream = try await endpoint.subscribe(
      query: changesSubscription,
      variables: ["after": .string(cursor), "sessionId": .string(sessionId.rawValue)],
      operationName: nil, viewer: nil)
    return stream.makeAsyncIterator()
  }

  /// After a model-slot switch, the suspended Router session has released
  /// the key, and the restored session owns it alone. A checkpoint that the
  /// restored session takes is a change of the ACP session, and its owner is
  /// the id of the ACP session.
  @Test
  func aTakeAfterASwitchIsAChangeOfTheACPSession() async throws {
    let fixture = try await Self.makeSnapshotFixture(
      loader: makeHookLayeredModelLoader(script: try Self.makeSnapshotScript()),
      label: "HookCompositionTests-switch-change")
    try await fixture.switchModelSlot(drainingHooks: true)
    var changes = try await Self.subscribeToChanges(of: fixture.sessionId, in: fixture)

    _ = try await Self.runTurn(Self.writePromptText, in: fixture)

    let reply = try Self.decode(
      try #require(try await changes.nextWithDeadline("the next element of changes")),
      as: ChangesPayload.self)
    #expect(reply.errors == nil)
    let acpSession = fixture.sessionId.rawValue
    #expect(reply.data?.changes == SessionChange(sessionId: acpSession, owner: acpSession))
    await fixture.close()
  }

  /// After a model-slot switch, the suspended Router session has released
  /// the key. A rollback of the ACP session acts as the restored session,
  /// and its checkpoint names the ACP session as its owner.
  @Test
  func aRollbackOfTheACPSessionAfterASwitchActsAsTheRestoredSession() async throws {
    let fixture = try await Self.makeSnapshotFixture(
      loader: makeHookLayeredModelLoader(script: try Self.makeSnapshotScript()),
      label: "HookCompositionTests-switch-rollback")
    try await fixture.switchModelSlot(drainingHooks: true)
    _ = try await Self.runTurn(Self.writePromptText, in: fixture)

    let rolledBack = try await Self.runTurn(Self.rollbackPromptText, in: fixture)

    #expect(rolledBack.toolCallText.contains(Self.rolledBackAnswer(by: fixture.sessionId)))
    await fixture.close()
  }

  /// After a model-slot switch, `list` of the `snapshots` group names the
  /// ACP session as the owner of a checkpoint that the restored session
  /// took.
  @Test
  func theListAfterASwitchNamesTheACPSessionAsOwner() async throws {
    let fixture = try await Self.makeSnapshotFixture(
      loader: makeHookLayeredModelLoader(script: try Self.makeSnapshotScript()),
      label: "HookCompositionTests-switch-list")
    try await fixture.switchModelSlot(drainingHooks: true)

    _ = try await Self.runTurn(Self.writePromptText, in: fixture)
    let listed = try await Self.runTurn(Self.listOwnersPromptText, in: fixture)

    #expect(listed.toolCallText.contains("\(Self.ownersLabel)\(fixture.sessionId.rawValue)"))
    await fixture.close()
  }

  /// Makes the git work tree of a snapshot proof: a repository on
  /// ``branchName`` with a commit that ignores the dotfolder and a commit
  /// that adds the note.
  ///
  /// - Parameter label: The directory label of the work tree.
  /// - Returns: The work tree.
  /// - Throws: The error of a git command.
  private static func makeSnapshotWorkTree(label: String) async throws -> URL {
    let cwd = makeResolvedDirectory(label: label)
    try await GitVerbSupport.makeRepository(in: cwd, branch: branchName)
    try await GitVerbSupport.commitFile(
      named: ".gitignore", text: gitIgnoreContent, message: "ignore the dotfolder", in: cwd)
    try await GitVerbSupport.commitFile(
      named: noteFileName, text: committedNoteContent, message: "add the note", in: cwd)
    return cwd
  }

  /// Makes a fixture of a snapshot proof: a git work tree from
  /// ``makeSnapshotWorkTree(label:)`` with the label and `-repo`, and a
  /// session in it over `loader`.
  ///
  /// - Parameters:
  ///   - loader: The model loader of the session.
  ///   - label: The directory label of the calling test.
  /// - Returns: The fixture, with its session open.
  /// - Throws: Whatever the work tree or the fixture throws.
  private static func makeSnapshotFixture(
    loader: any ModelLoader, label: String
  ) async throws -> ScriptedPromptFixture {
    let cwd = try await makeSnapshotWorkTree(label: "\(label)-repo")
    return try await ScriptedPromptFixture.make(
      loader: loader, label: label, workingDirectory: cwd)
  }

  // MARK: - The snapshots of the stub-script model

  /// The name of the script file of the stub-script model.
  private static let stubScriptFileName = "stub-script.json"

  /// The text of the second pass of a stub-script session: the answer of
  /// the model after the tool call.
  private static let stubFinalText = "the tool call is done"

  /// The snippet that reads the note through the files capability. It
  /// changes no file.
  private static var readCode: String {
    """
    const read = await tools.files.read({ path: "\(noteFileName)" });
    return read.correction ? read.correction : "read";
    """
  }

  /// With the stub-script model of the composition
  /// (`ACP_AGENT_STUB_SCRIPT`), a `runCode` call that writes a file in a
  /// git work tree makes one checkpoint of that file.
  @Test
  func aStubScriptToolCallThatWritesAFileMakesOneCheckpointOfThatFile() async throws {
    let fixture = try await Self.makeStubScriptFixture(
      code: Self.writeCode, label: "HookCompositionTests-stub-write")

    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.writePromptText)
    let checkpoints = try await Self.ownCheckpoints(of: fixture)

    #expect(checkpoints.map(\.files) == [[Self.noteFileName]])
    await fixture.close()
  }

  /// With the stub-script model of the composition, a `runCode` call that
  /// changes no file makes no checkpoint.
  @Test
  func aStubScriptToolCallThatChangesNoFileMakesNoCheckpoint() async throws {
    let fixture = try await Self.makeStubScriptFixture(
      code: Self.readCode, label: "HookCompositionTests-stub-read")

    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.writePromptText)
    let checkpoints = try await Self.ownCheckpoints(of: fixture)

    #expect(checkpoints.isEmpty)
    await fixture.close()
  }

  /// The checkpoints that the session of `fixture` owns on the timeline of
  /// its working directory.
  ///
  /// - Parameter fixture: The wired fixture.
  /// - Returns: The checkpoints, oldest first.
  /// - Throws: The error of the store.
  private static func ownCheckpoints(of fixture: ScriptedPromptFixture) async throws
    -> [Checkpoint]
  {
    try await fixture.harness.agent.hooks.snapshotStore.checkpoints(
      sessionKey: AgentHome.projectKey(of: fixture.cwd), owner: fixture.sessionId.rawValue)
  }

  /// Makes a fixture of a stub-script proof: a snapshot fixture from
  /// ``makeSnapshotFixture(loader:label:)`` over the loader that the
  /// composition makes for a stub script file. The script has one
  /// session, which the prompt ``writePromptText`` chooses: its first pass
  /// calls `runCode` with `code`, and its second pass answers
  /// ``stubFinalText``.
  ///
  /// - Parameters:
  ///   - code: The snippet of the `runCode` call.
  ///   - label: The directory label of the calling test.
  /// - Returns: The fixture, with its session open.
  /// - Throws: Whatever the work tree, the script file or the fixture
  ///   throws.
  private static func makeStubScriptFixture(code: String, label: String) async throws
    -> ScriptedPromptFixture
  {
    let scriptFile = makeResolvedDirectory(label: "\(label)-script")
      .appendingPathComponent(stubScriptFileName, isDirectory: false)
    try makeStubScriptData(code: code).write(to: scriptFile)
    return try await makeSnapshotFixture(
      loader: try ComposedAgent.makeStubLoader(gatedBy: nil, scriptedBy: scriptFile.path),
      label: label)
  }

  /// The JSON of the stub script of ``makeStubScriptFixture(code:label:)``.
  ///
  /// - Parameter code: The snippet of the `runCode` call.
  /// - Returns: The JSON data.
  /// - Throws: The JSON-encoding error.
  private static func makeStubScriptData(code: String) throws -> Data {
    let toolCall: [String: Any] = [
      "toolCall": [
        "name": ScriptedPromptFixture.runCodeToolName, "arguments": ["code": code],
      ]
    ]
    let session: [String: Any] = [
      "match": ["promptContains": writePromptText],
      "passes": [[toolCall], [["text": stubFinalText]]],
    ]
    return try JSONSerialization.data(withJSONObject: ["sessions": [session]])
  }

  // MARK: - The removal of a timeline

  /// The owner ID of the second owner that opens the session key beside
  /// the session.
  private static let secondOwner = "HookCompositionTests-second-owner"

  /// The session key of the log record proof.
  private static let loggedSessionKey = "01M5D4G51WVGFCTAEQK67NKW5X"

  /// Makes a fixture in a git work tree, and runs one prompt whose tool
  /// call writes the note. Thus the session key has a shadow folder with a
  /// checkpoint.
  ///
  /// - Parameter label: The directory label of the calling test.
  /// - Returns: The fixture, with its session open.
  /// - Throws: Whatever the work tree, the fixture or the prompt throws.
  private static func makeWrittenSnapshotFixture(label: String) async throws
    -> ScriptedPromptFixture
  {
    let fixture = try await makeSnapshotFixture(
      loader: makeHookLayeredModelLoader(
        script: try ScriptedPromptFixture.makeToolPromptScript(code: writeCode)), label: label)
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: writePromptText, count: 1)
    return fixture
  }

  /// Empty Trash of the only session of a working directory removes the
  /// shadow folder of the key of that directory after a turn that made a
  /// checkpoint.
  @Test
  func aSessionDeleteRemovesTheTimelineOfItsSessionKey() async throws {
    let fixture = try await Self.makeWrittenSnapshotFixture(label: "HookCompositionTests-delete")
    let store = fixture.harness.agent.hooks.snapshotStore
    let sessionKey = AgentHome.projectKey(of: fixture.cwd)
    #expect(
      !(try await store.checkpoints(sessionKey: sessionKey, owner: fixture.sessionId.rawValue))
        .isEmpty)
    #expect(try await store.shadowSessionKeys().contains(sessionKey))

    try await Self.deleteForGood(fixture.sessionId, on: fixture)

    #expect(!(try await store.shadowSessionKeys()).contains(sessionKey))
    await fixture.close()
  }

  /// An Empty Trash through the session directory, not through the ACP
  /// method of the agent, also removes the shadow folder of the key: the
  /// deletion host reads the working folder from the summary of the
  /// deleted session (card ^r7z1xg9).
  @Test
  func anEmptyTrashThroughTheDirectoryRemovesTheTimelineOfItsSessionKey() async throws {
    let fixture = try await Self.makeWrittenSnapshotFixture(
      label: "HookCompositionTests-directory-empty")
    let store = fixture.harness.agent.hooks.snapshotStore
    let sessionKey = AgentHome.projectKey(of: fixture.cwd)
    let directory = fixture.harness.agent.sessionDirectory
    let id = try #require(ULID(ulidString: fixture.sessionId.rawValue))
    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))
    _ = try await directory.trash(id, by: .user(clientID: "test"))

    _ = try await directory.emptyTrash([id], by: .user(clientID: "test"))

    #expect(!(try await store.shadowSessionKeys()).contains(sessionKey))
    await fixture.close()
  }

  /// When a second owner has the session key open, Empty Trash succeeds
  /// and the shadow folder of the key stays.
  @Test
  func aSessionDeleteKeepsTheTimelineThatASecondOwnerHasOpen() async throws {
    let fixture = try await Self.makeWrittenSnapshotFixture(
      label: "HookCompositionTests-delete-shared")
    let store = fixture.harness.agent.hooks.snapshotStore
    let sessionKey = AgentHome.projectKey(of: fixture.cwd)
    try await store.open(
      sessionKey: sessionKey, owner: Self.secondOwner, workingDirectory: fixture.cwd)

    try await Self.deleteForGood(fixture.sessionId, on: fixture)

    #expect(try await store.shadowSessionKeys().contains(sessionKey))
    await store.release(sessionKey: sessionKey, owner: Self.secondOwner)
    await fixture.close()
  }

  /// Two sessions in one working directory: the delete of one keeps the
  /// timeline of the directory while the other session is left, also when
  /// that session is closed, and the delete of the last one removes it.
  @Test
  func aSessionDeleteKeepsTheTimelineUntilTheLastSessionOfItsWorkingDirectory() async throws {
    let fixture = try await Self.makeWrittenSnapshotFixture(
      label: "HookCompositionTests-delete-last")
    let store = fixture.harness.agent.hooks.snapshotStore
    let sessionKey = AgentHome.projectKey(of: fixture.cwd)
    let second = try await Self.openSession(on: fixture, in: fixture.cwd)
    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))

    try await Self.deleteForGood(second, on: fixture)
    let keptAfterTheFirstDelete = try await store.shadowSessionKeys().contains(sessionKey)
    try await Self.deleteForGood(fixture.sessionId, on: fixture)

    #expect(keptAfterTheFirstDelete)
    #expect(!(try await store.shadowSessionKeys()).contains(sessionKey))
    await fixture.close()
  }

  /// A move to the Trash of the last session of a working directory keeps
  /// the shadow folder of its key, and after Put Back the `snapshots`
  /// endpoint gives the same checkpoints as before the move (card
  /// ^618h1fj).
  @Test
  func aMoveToTheTrashKeepsTheTimelineAndPutBackShowsTheSameCheckpoints() async throws {
    let fixture = try await Self.makeWrittenSnapshotFixture(
      label: "HookCompositionTests-trash-keeps")
    let store = fixture.harness.agent.hooks.snapshotStore
    let sessionKey = AgentHome.projectKey(of: fixture.cwd)
    let before = try await Self.ownedCheckpoints(of: fixture.sessionId, in: fixture)

    _ = try await fixture.harness.connection.deleteSession(
      DeleteSessionRequest(sessionId: fixture.sessionId))
    await fixture.harness.agent.hooks.dispatcher.drain()
    let keptInTheTrash = try await store.shadowSessionKeys().contains(sessionKey)
    _ = try await fixture.harness.connection.putBackSession(
      SAH.Trash.PutBackRequest(sessionId: fixture.sessionId))

    #expect(keptInTheTrash)
    #expect(!before.isEmpty)
    #expect(try await Self.ownedCheckpoints(of: fixture.sessionId, in: fixture) == before)
    await fixture.close()
  }

  /// Empty Trash of one session keeps the timeline of the working
  /// directory while another session of that directory is in the Trash
  /// and not emptied: a session in the Trash still counts (card
  /// ^618h1fj).
  @Test
  func anEmptyTrashKeepsTheTimelineWhileAnotherSessionOfTheKeyIsInTheTrash() async throws {
    let fixture = try await Self.makeWrittenSnapshotFixture(
      label: "HookCompositionTests-trash-counts")
    let store = fixture.harness.agent.hooks.snapshotStore
    let sessionKey = AgentHome.projectKey(of: fixture.cwd)
    let second = try await Self.openSession(on: fixture, in: fixture.cwd)
    _ = try await fixture.harness.connection.deleteSession(
      DeleteSessionRequest(sessionId: fixture.sessionId))

    try await Self.deleteForGood(second, on: fixture)

    #expect(try await store.shadowSessionKeys().contains(sessionKey))
    await fixture.close()
  }

  /// Moves a session to the Trash with `session/delete`, and then deletes it
  /// for good with Empty Trash (card ^q293d42).
  ///
  /// - Parameters:
  ///   - sessionId: The session.
  ///   - fixture: The fixture of the session.
  /// - Throws: The error of a request.
  private static func deleteForGood(
    _ sessionId: SessionId, on fixture: ScriptedPromptFixture
  ) async throws {
    _ = try await fixture.harness.connection.deleteSession(
      DeleteSessionRequest(sessionId: sessionId))
    _ = try await fixture.harness.connection.emptyTrash(
      SAH.Trash.EmptyTrashRequest(sessionIds: [sessionId]))
  }

  /// `session/close` keeps the shadow folder of the session key, so the
  /// timeline stays for a resume.
  @Test
  func aSessionCloseKeepsTheTimelineOfItsSessionKey() async throws {
    let fixture = try await Self.makeWrittenSnapshotFixture(label: "HookCompositionTests-close")
    let store = fixture.harness.agent.hooks.snapshotStore

    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))
    await fixture.harness.agent.hooks.dispatcher.drain()

    #expect(try await store.shadowSessionKeys().contains(AgentHome.projectKey(of: fixture.cwd)))
    await fixture.close()
  }

  /// The log record of a kept or failed timeline removal names only the
  /// session key and, for a failure, the case of the error without its
  /// payload.
  ///
  /// - Parameters:
  ///   - error: The error of the removal, or `nil` for a kept timeline.
  ///   - expectedCase: The error case that the record names, or `nil`.
  @Test(
    arguments: [
      (nil, nil),
      (SnapshotError.unavailable, "unavailable"),
      (SnapshotError.sessionKeyOpen, "sessionKeyOpen"),
      (SnapshotError.invalidCheckpoint(index: Self.baselineIndex), "invalidCheckpoint"),
    ] as [(SnapshotError?, String?)])
  func theLogOfATimelineRemovalNamesOnlyTheKeyAndTheErrorCase(
    error: SnapshotError?, expectedCase: String?
  ) {
    let metadata = ACPAgentTelemetry.snapshotKeyMetadata(Self.loggedSessionKey, error: error)

    var expected: Logger.Metadata = [
      ACPAgentTelemetry.LogMetadataKey.snapshotSessionKey: "\(Self.loggedSessionKey)"
    ]
    if let expectedCase {
      expected[ACPAgentTelemetry.LogMetadataKey.errorCase] = "\(expectedCase)"
    }
    #expect(metadata == expected)
  }

  // MARK: - A session with no snapshots

  /// The file that ``secondOwner`` writes before its checkpoint.
  private static let secondNoteFileName = "second-note.txt"

  /// The content that ``secondOwner`` writes into ``secondNoteFileName``.
  /// No log record and no span may hold it.
  private static let secondNoteContent = "the note of the second owner"

  /// The text before the cause in the message of `SNAPSHOTS_NOT_AVAILABLE`
  /// of the `snapshots` group for a session with no snapshots.
  private static let notAvailablePrefix = "Snapshots are not available for this session: "

  /// The text after the cause in the message of `SNAPSHOTS_NOT_AVAILABLE`
  /// of the `snapshots` group for a session with no snapshots.
  private static let stopCallingSnapshotsText =
    "The session gets no snapshot until it opens its session key again."

  /// The metadata key of the session key in a log record of `SnapshotHook`.
  private static let hookSessionKeyMetadataKey = "sessionKey"

  /// A resume in a work tree that is not the work tree of the timeline of
  /// the session key. The open of the `SessionStart` gets
  /// `workingDirectoryMismatch`. The turn ends normally, and
  /// `list` of the `snapshots` group gives the error with that cause, not
  /// a thrown error and not the checkpoint of the second owner of the key.
  @Test
  func aSessionWithAWorkingDirectoryMismatchEndsItsTurnWithNoSnapshots() async throws {
    try await TelemetryCapture.run(forbidding: [Self.secondNoteContent]) { context in
      let mismatched = try await Self.makeMismatchedSession(
        script: try Self.makeSnapshotScript(), label: "HookCompositionTests-mismatch")

      let listed = try await Self.runTurn(Self.listPromptText, in: mismatched.fixture)

      Self.expectNoSnapshots(in: listed, cause: .workingDirectoryMismatch)
      try Self.expectOneFailureRecord(
        in: context.logRecords, sessionKey: mismatched.sessionKey,
        error: .workingDirectoryMismatch,
        workTrees: [mismatched.fixture.cwd, mismatched.otherWorkTree])
      await mismatched.release()
    }
  }

  /// A second `SnapshotStore` on the same snapshot folder moves the
  /// timeline ref of the session key after the `SessionStart` of the
  /// session. The next snapshot of the session gets `timelineConflict`.
  /// The turn of that snapshot ends normally, the next turn ends normally
  /// too, and `list` of the `snapshots` group gives the error with that
  /// cause, not a thrown error and not the checkpoints of the second store.
  @Test
  func aSessionWithATimelineConflictEndsItsTurnWithNoSnapshots() async throws {
    try await TelemetryCapture.run(forbidding: [Self.secondNoteContent]) { context in
      let conflicted = try await Self.makeConflictedSession(
        script: try Self.makeSnapshotScript(), label: "HookCompositionTests-conflict")

      let written = try await Self.runTurn(Self.writePromptText, in: conflicted.fixture)
      let listed = try await Self.runTurn(Self.listPromptText, in: conflicted.fixture)

      #expect(written.stopReason == .endTurn)
      Self.expectNoSnapshots(in: listed, cause: .timelineConflict)
      try Self.expectOneFailureRecord(
        in: context.logRecords, sessionKey: conflicted.sessionKey, error: .timelineConflict,
        workTrees: [conflicted.fixture.cwd])
      await conflicted.release()
    }
  }

  // MARK: - The snapshots group of `graphql` in a session with no snapshots

  /// The marker of the prompt that lists the snapshots through `graphql`.
  private static let graphQLListPromptText = "list the snapshots through graphql now"

  /// The marker of the prompt that shows one snapshot through `graphql`.
  private static let graphQLShowPromptText = "show the snapshot through graphql now"

  /// The code of the error of the `snapshots` group for a session with no
  /// snapshots.
  private static let notAvailableCode = "SNAPSHOTS_NOT_AVAILABLE"

  /// The `graphql` document that lists the snapshots of the session of the call.
  private static let graphQLListQuery = "{ snapshots { list { items { id files } } } }"

  /// The index of the checkpoint of ``secondOwner`` on the timeline of the
  /// key: the first checkpoint after the baseline.
  private static let secondOwnerCheckpointIndex = 1

  /// The name of the file of the arguments of the `show` call. The test
  /// writes it when it knows the id of the session.
  private static let showArgumentsFileName = "show-arguments.json"

  /// The arguments of a call of `graphql` with `query`.
  ///
  /// - Parameter query: The GraphQL document.
  /// - Returns: The JSON text.
  /// - Throws: The encoding error.
  private static func graphQLArguments(query: String) throws -> String {
    String(decoding: try JSONEncoder().encode(["query": query]), as: UTF8.self)
  }

  /// The script of a snapshot proof with the two `graphql` prompts: the list
  /// prompt calls `snapshots { list }`, and the show prompt calls
  /// `snapshots { show }` with the arguments in `showArguments`.
  ///
  /// - Parameter showArguments: The file of the arguments of the `show` call.
  /// - Returns: The script.
  /// - Throws: The arguments-encoding error.
  private static func makeGraphQLSnapshotScript(showArguments: URL) throws
    -> [ScriptedPassStep]
  {
    let list = ScriptedPassStep.toolCall(
      name: ToolCatalog.graphQLToolName,
      argumentsJSON: try graphQLArguments(query: graphQLListQuery))
    let show = ScriptedPassStep.toolCallFromFile(
      name: ToolCatalog.graphQLToolName, path: showArguments.path)
    return [
      .onPrompt(containing: graphQLListPromptText, play: [list, .endPass]),
      .onPrompt(containing: graphQLShowPromptText, play: [show, .endPass]),
    ] + (try makeSnapshotScript())
  }

  /// Writes the arguments of the `show` call: the id of the checkpoint of
  /// ``secondOwner`` as an id of a snapshot of `sessionId`.
  ///
  /// - Parameters:
  ///   - sessionId: The session of the call.
  ///   - file: The file of the arguments.
  /// - Throws: The encoding or the write error.
  private static func writeShowArguments(sessionId: SessionId, to file: URL) throws {
    let id = "\(sessionId.rawValue):\(secondOwnerCheckpointIndex)"
    try graphQLArguments(query: #"{ snapshots { show(id: "\#(id)") { id files } } }"#)
      .write(to: file, atomically: true, encoding: .utf8)
  }

  /// Lists and shows the snapshots of the session of `fixture` through
  /// `graphql`, and expects for each call that the turn ends normally, the
  /// call gives ``notAvailableCode``, and no item of ``secondOwner`` comes.
  ///
  /// - Parameters:
  ///   - fixture: The wired fixture, with a session with no snapshots.
  ///   - showArguments: The file of the arguments of the `show` call.
  ///   - sourceLocation: The source location that each issue names.
  /// - Throws: Whatever the write or a turn throws.
  private static func expectNoSnapshotThroughGraphQL(
    in fixture: ScriptedPromptFixture, showArguments: URL,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async throws {
    try writeShowArguments(sessionId: fixture.sessionId, to: showArguments)
    let listed = try await runTurn(graphQLListPromptText, in: fixture)
    let shown = try await runTurn(graphQLShowPromptText, in: fixture)
    for turn in [listed, shown] {
      #expect(turn.stopReason == .endTurn, sourceLocation: sourceLocation)
      #expect(turn.toolCallText.contains(notAvailableCode), sourceLocation: sourceLocation)
      #expect(!turn.toolCallText.contains(secondNoteFileName), sourceLocation: sourceLocation)
    }
  }

  /// The file of the arguments of the `show` call of one test.
  ///
  /// - Parameter label: The label of the test.
  /// - Returns: The file, in a new folder.
  private static func showArgumentsFile(label: String) -> URL {
    makeResolvedDirectory(label: "\(label)-arguments")
      .appendingPathComponent(showArgumentsFileName, isDirectory: false)
  }

  /// A session whose resume got `workingDirectoryMismatch` reads no
  /// snapshot through the `snapshots` group of `graphql`: `list` and `show`
  /// give `SNAPSHOTS_NOT_AVAILABLE`, never the checkpoint of the second
  /// owner of the key (card ^bybmrt0).
  @Test
  func aSessionWithAWorkingDirectoryMismatchReadsNoSnapshotThroughGraphQL() async throws {
    let label = "HookCompositionTests-graphql-mismatch"
    let showArguments = Self.showArgumentsFile(label: label)
    let mismatched = try await Self.makeMismatchedSession(
      script: try Self.makeGraphQLSnapshotScript(showArguments: showArguments), label: label)

    try await Self.expectNoSnapshotThroughGraphQL(
      in: mismatched.fixture, showArguments: showArguments)
    await mismatched.release()
  }

  /// A session whose snapshot got `timelineConflict` reads no snapshot
  /// through the `snapshots` group of `graphql`: `list` and `show` give
  /// `SNAPSHOTS_NOT_AVAILABLE`, never the checkpoint of the second store
  /// (card ^bybmrt0).
  @Test
  func aSessionWithATimelineConflictReadsNoSnapshotThroughGraphQL() async throws {
    let label = "HookCompositionTests-graphql-conflict"
    let showArguments = Self.showArgumentsFile(label: label)
    let conflicted = try await Self.makeConflictedSession(
      script: try Self.makeGraphQLSnapshotScript(showArguments: showArguments), label: label)
    _ = try await Self.runTurn(Self.writePromptText, in: conflicted.fixture)

    try await Self.expectNoSnapshotThroughGraphQL(
      in: conflicted.fixture, showArguments: showArguments)
    await conflicted.release()
  }

  /// A session with no snapshots, and the owner of the checkpoint that the
  /// session must not read.
  private struct SessionWithNoSnapshots {
    /// The wired fixture.
    let fixture: ScriptedPromptFixture

    /// The store that holds the checkpoint of ``HookCompositionTests/secondOwner``.
    let store: SnapshotStore

    /// The session key of the session.
    let sessionKey: String

    /// The git work tree of the checkpoint of the second owner.
    let otherWorkTree: URL

    /// Releases the key of the second owner and closes the fixture.
    func release() async {
      await store.release(sessionKey: sessionKey, owner: HookCompositionTests.secondOwner)
      await fixture.close()
    }
  }

  /// A session that a resume in another work tree left with no snapshots:
  /// the session closes, its timeline goes, ``secondOwner`` takes a
  /// checkpoint of the key in another work tree, and the session resumes.
  ///
  /// - Parameters:
  ///   - script: The script of the model.
  ///   - label: The directory label of the calling test.
  /// - Returns: The session.
  /// - Throws: Whatever the fixture, the store or the wire throws.
  private static func makeMismatchedSession(script: [ScriptedPassStep], label: String)
    async throws -> SessionWithNoSnapshots
  {
    let fixture = try await makeSnapshotFixture(
      loader: makeHookLayeredModelLoader(script: script), label: label)
    let store = fixture.harness.agent.hooks.snapshotStore
    let sessionKey = AgentHome.projectKey(of: fixture.cwd)
    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))
    await fixture.harness.agent.hooks.dispatcher.drain()
    try await store.remove(sessionKey: sessionKey)
    let otherWorkTree = try await makeSnapshotWorkTree(label: "\(label)-other-repo")
    try await takeSecondOwnerCheckpoint(
      in: store, sessionKey: sessionKey, workTree: otherWorkTree)
    _ = try await fixture.harness.connection.resumeSession(
      ResumeSessionRequest(
        cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId))
    return SessionWithNoSnapshots(
      fixture: fixture, store: store, sessionKey: sessionKey, otherWorkTree: otherWorkTree)
  }

  /// A session whose timeline a second store moves after its
  /// `SessionStart`: its next snapshot gets `timelineConflict`.
  ///
  /// - Parameters:
  ///   - script: The script of the model.
  ///   - label: The directory label of the calling test.
  /// - Returns: The session, with the second store.
  /// - Throws: Whatever the fixture or the store throws.
  private static func makeConflictedSession(script: [ScriptedPassStep], label: String)
    async throws -> SessionWithNoSnapshots
  {
    let fixture = try await makeSnapshotFixture(
      loader: makeHookLayeredModelLoader(script: script), label: label)
    let sessionKey = AgentHome.projectKey(of: fixture.cwd)
    await fixture.harness.agent.hooks.dispatcher.drain()
    let secondStore = SnapshotStore(
      directory: AgentHooks.snapshotDirectory(
        in: fixture.harness.agent.hooks.dispatcher.dataDirectory))
    try await takeSecondOwnerCheckpoint(
      in: secondStore, sessionKey: sessionKey, workTree: fixture.cwd)
    return SessionWithNoSnapshots(
      fixture: fixture, store: secondStore, sessionKey: sessionKey, otherWorkTree: fixture.cwd)
  }

  /// Opens `sessionKey` in `store` for ``secondOwner`` in `workTree`,
  /// writes ``secondNoteFileName`` there, and takes a checkpoint. Thus the
  /// key has a checkpoint that is not a checkpoint of the session.
  ///
  /// - Parameters:
  ///   - store: The store that opens the key.
  ///   - sessionKey: The session key.
  ///   - workTree: The git work tree of the second owner.
  /// - Throws: The error of the open, of the write or of the take, or a
  ///   failed requirement when the take makes no checkpoint.
  private static func takeSecondOwnerCheckpoint(
    in store: SnapshotStore, sessionKey: String, workTree: URL
  ) async throws {
    try await store.open(sessionKey: sessionKey, owner: secondOwner, workingDirectory: workTree)
    try secondNoteContent.write(
      to: workTree.appendingPathComponent(secondNoteFileName, isDirectory: false), atomically: true,
      encoding: .utf8)
    let checkpoint = try await store.take(
      sessionKey: sessionKey, owner: secondOwner, trigger: .manual(label: nil))
    _ = try #require(checkpoint)
  }

  /// Expects that `turn` ended normally, and that its read of `list` of the
  /// `snapshots` group gave the `SNAPSHOTS_NOT_AVAILABLE` message with
  /// `cause` and no checkpoint count.
  ///
  /// - Parameters:
  ///   - turn: The turn that listed the snapshots.
  ///   - cause: The cause that the correction names.
  ///   - sourceLocation: The source location that each issue names.
  private static func expectNoSnapshots(
    in turn: SnapshotTurn, cause: SnapshotUnavailableCause,
    sourceLocation: SourceLocation = #_sourceLocation
  ) {
    #expect(turn.stopReason == .endTurn, sourceLocation: sourceLocation)
    let correction = "\(notAvailablePrefix)\(cause.rawValue). \(stopCallingSnapshotsText)"
    #expect(turn.toolCallText.contains(correction), sourceLocation: sourceLocation)
    #expect(!turn.toolCallText.contains(checkpointCountLabel), sourceLocation: sourceLocation)
  }

  /// Expects one error record of `SnapshotHook` for `sessionKey`. Its
  /// message ends with the case name of `error`, and its message and its
  /// metadata hold no path of `workTrees`.
  ///
  /// - Parameters:
  ///   - records: The log records of the capture.
  ///   - sessionKey: The session key that the record names.
  ///   - error: The error whose case the record names.
  ///   - workTrees: The work trees whose paths the record must not hold.
  ///   - sourceLocation: The source location that each issue names.
  /// - Throws: A failed requirement when the records hold no such record.
  private static func expectOneFailureRecord(
    in records: [TelemetryCapture.LogRecord], sessionKey: String, error: SnapshotError,
    workTrees: [URL],
    sourceLocation: SourceLocation = #_sourceLocation
  ) throws {
    let failures = records.filter { record in
      record.level == .error && record.metadata[hookSessionKeyMetadataKey] == .string(sessionKey)
    }
    #expect(failures.count == 1, sourceLocation: sourceLocation)
    let failure = try #require(failures.first, sourceLocation: sourceLocation)
    let message = failure.message.description
    #expect(
      message.hasSuffix(": \(ACPAgentTelemetry.errorCaseName(of: error))"),
      sourceLocation: sourceLocation)
    let texts = [message] + failure.metadata.values.map(\.description)
    let paths = workTrees.map(\.path)
    #expect(
      !texts.contains { text in paths.contains { text.contains($0) } },
      sourceLocation: sourceLocation)
  }

  // MARK: - The end of the connection

  /// When the client goes away, the connection frees its session (ACPA-5d),
  /// and the host then closes each open session
  /// (``RoutedACPAgent/closeOpenSessions()``), which waits until the
  /// dispatcher delivered each post event. Thus the `SessionEnd` of a slow
  /// visitor is delivered before the close returns.
  @Test
  func theHostCloseReturnsAfterTheDispatcherDrained() async throws {
    let milestones = WatchedValue<[TeardownMilestone]>([])
    let gate = WatchedValue(false)
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta("an answer"), .endPass], label: "HookCompositionTests-teardown",
      hookVisitors: [GatedSessionEndVisitor(milestones: milestones, gate: gate)])
    let agent = fixture.harness.agent

    await ConnectionCloseTests.dropClientEnd(of: fixture.harness)
    let teardown = Task {
      await agent.waitForTeardown(of: fixture.harness.routedConnection.id)
      await agent.closeOpenSessions()
      milestones.update { $0.append(.teardownReturned) }
    }
    _ = try await milestones.wait(for: "the SessionEnd delivery started") {
      $0.contains(.sessionEndEntered)
    }
    gate.update { $0 = true }
    await teardown.value

    // No `fixture.close()`: the client end is gone, so a `session/close`
    // cannot go out. The suite trait closes the harness.
    #expect(milestones.value == [.sessionEndEntered, .sessionEndDelivered, .teardownReturned])
  }
}

// MARK: - The recording visitors

/// One hook event that a ``RecordingHookVisitor`` got.
struct RecordedHookEvent: Sendable, Equatable {
  /// The type of a hook event, with the origin of a `SessionStart`.
  enum Kind: Sendable, Equatable {
    /// A `SessionStart`, with its origin.
    case sessionStart(SessionOrigin)
    /// A `PrePrompt`.
    case prePrompt
    /// A `PreToolUse`.
    case preToolUse
    /// A `PreToolResult`.
    case preToolResult
    /// A `PostToolUse`.
    case postToolUse
    /// A `PostPrompt`.
    case postPrompt
    /// A `SessionEnd`.
    case sessionEnd
  }

  /// The type of the event.
  let kind: Kind

  /// The session of the event.
  let session: HookSession

  /// `true` when the event is a `SessionStart`.
  var isSessionStart: Bool {
    if case .sessionStart = kind { return true }
    return false
  }

  /// The kinds of `kinds` in the order of their first occurrence. A prompt
  /// can run more than one pass, and each pass can send the same kind
  /// again.
  ///
  /// - Parameter kinds: The kinds, in the order of delivery.
  /// - Returns: Each kind one time, in the order of its first occurrence.
  static func firstOccurrences(of kinds: [Kind]) -> [Kind] {
    kinds.enumerated().filter { index, kind in !kinds[..<index].contains(kind) }.map(\.element)
  }
}

/// A visitor that records each hook event that it gets, and changes nothing.
/// Each pre method gives the default `.proceed`.
struct RecordingHookVisitor: HookVisitor {
  /// The recorded events, in the order of delivery.
  let events = WatchedValue<[RecordedHookEvent]>([])

  /// Records a `PrePrompt`.
  ///
  /// - Parameter context: The session and the event.
  /// - Returns: `.proceed`.
  func pre(_ context: HookContext<PrePrompt>) async -> PreDecision<PrePrompt> {
    record(.prePrompt, of: context.session)
    return .proceed
  }

  /// Records a `PreToolUse`.
  ///
  /// - Parameter context: The session and the event.
  /// - Returns: `.proceed`.
  func pre(_ context: HookContext<PreToolUse>) async -> PreDecision<PreToolUse> {
    record(.preToolUse, of: context.session)
    return .proceed
  }

  /// Records a `PreToolResult`.
  ///
  /// - Parameter context: The session and the event.
  /// - Returns: `.proceed`.
  func pre(_ context: HookContext<PreToolResult>) async -> PreDecision<PreToolResult> {
    record(.preToolResult, of: context.session)
    return .proceed
  }

  /// Records a `SessionStart` with its origin.
  ///
  /// - Parameter context: The session and the event.
  func post(_ context: HookContext<SessionStart>) async {
    record(.sessionStart(context.event.origin), of: context.session)
  }

  /// Records a `SessionEnd`.
  ///
  /// - Parameter context: The session and the event.
  func post(_ context: HookContext<SessionEnd>) async {
    record(.sessionEnd, of: context.session)
  }

  /// Records a `PostPrompt`.
  ///
  /// - Parameter context: The session and the event.
  func post(_ context: HookContext<PostPrompt>) async {
    record(.postPrompt, of: context.session)
  }

  /// Records a `PostToolUse`.
  ///
  /// - Parameter context: The session and the event.
  func post(_ context: HookContext<PostToolUse>) async {
    record(.postToolUse, of: context.session)
  }

  /// Appends one event to ``events``.
  ///
  /// - Parameters:
  ///   - kind: The type of the event.
  ///   - session: The session of the event.
  private func record(_ kind: RecordedHookEvent.Kind, of session: HookSession) {
    events.update { $0.append(RecordedHookEvent(kind: kind, session: session)) }
  }
}

/// A step of the teardown proof, in the order that the proof records it.
enum TeardownMilestone: Sendable, Equatable {
  /// The visitor got the `SessionEnd`, and waits for the gate.
  case sessionEndEntered
  /// The visitor ended its work on the `SessionEnd`.
  case sessionEndDelivered
  /// `closeOpenSessions()` returned, after the connection teardown.
  case teardownReturned
}

/// A visitor whose work on a `SessionEnd` waits until a gate opens. Thus the
/// delivery of the `SessionEnd` ends only after the test opens the gate.
struct GatedSessionEndVisitor: HookVisitor {
  /// The log that the visitor writes its milestones into.
  let milestones: WatchedValue<[TeardownMilestone]>

  /// The gate. The delivery of a `SessionEnd` waits until it is `true`.
  let gate: WatchedValue<Bool>

  /// Records the start of the delivery, waits for the gate, and records the
  /// end of the delivery. When the wait fails, the visitor records an issue
  /// and does not record the end, so the test fails.
  ///
  /// - Parameter context: The session and the event.
  func post(_ context: HookContext<SessionEnd>) async {
    milestones.update { $0.append(.sessionEndEntered) }
    do {
      _ = try await gate.wait(for: "the gate opens") { $0 }
    } catch {
      Issue.record("the wait for the gate failed, so the delivery did not wait for it: \(error)")
      return
    }
    milestones.update { $0.append(.sessionEndDelivered) }
  }
}

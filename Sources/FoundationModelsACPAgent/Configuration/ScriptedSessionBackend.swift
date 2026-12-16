import Foundation
import FoundationModels
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRouter
import Synchronization

/// A session backend that plays a script: text deltas, known tool calls
/// with fixed arguments, and a pass end.
///
/// The ``ScriptedPlaybook`` of the backend gives the steps of each
/// generating call. A playbook of one script plays that script from the
/// start at every call.
///
/// The synthesized transcript has the shape a real model session's has,
/// so a recording over it is a recording of a real pass shape (task
/// ^jz016kq):
///
/// - one leading `.instructions` entry, made once and never rewritten,
///   carrying the session instructions and one `Transcript.ToolDefinition`
///   per handed tool;
/// - one `.prompt` entry per generating call, before the play;
/// - one `.reasoning` entry in a pass that plays a
///   ``ScriptedPassStep/reasoning(_:)`` step. Each such step makes its text
///   longer, and ``transcriptUpdates()`` shows each change while the pass
///   runs, as the live SDK session does (task ^k51h6bb);
/// - a `.toolCalls` entry before each played invocation and a
///   `.toolOutput` entry after it, so Router's transcript diff derives
///   the `toolCall` and `toolStatus` session events for the tier-2
///   projection proofs;
/// - one `.response` entry after a play that reached the pass end. A
///   failing or cancelled play appends none, as a real failed pass
///   records none.
///
/// The entries are SDK `Transcript` values with public initializers,
/// never Router recording values.
///
/// A class, not a struct, because `LanguageModelSessionBackend`
/// requires `AnyObject`. The one mutable member is guarded by a
/// `Mutex`, so its `Sendable` conformance stays compiler-checked.
public final class ScriptedSessionBackend: LanguageModelSessionBackend {
  /// The prefix of every synthesized SDK tool-call id. The suffix is
  /// the one-based ordinal of the call, so a test addresses the first
  /// scripted call as `scripted-call-1`. A backend that starts from
  /// seeded entries counts the tool calls of those entries first.
  public static let scriptedCallIdPrefix = "scripted-call-"

  /// The schema name the synthesized structured output segment
  /// declares. The value only satisfies the SDK initializer.
  private static let outputSchemaName = "ScriptedToolOutput"

  /// The synthesized transcript of one backend: the SDK entries the
  /// played tool calls appended, and how many tool calls played —
  /// the source of the deterministic scripted call ids.
  private struct SynthesizedTranscript {
    /// The appended SDK entries, in append order.
    var entries: [Transcript.Entry] = []

    /// The number of tool calls played so far, with the tool calls of
    /// the seeded entries.
    var playedToolCallCount = 0

    /// The `.reasoning` entry of the pass in flight, or `nil` before
    /// the first reasoning step of the pass.
    var liveReasoning: LiveReasoning?

    /// The continuation of each open ``transcriptUpdates()`` stream, by
    /// the key of the stream.
    var observers: [Int: AsyncStream<[Transcript.Entry]>.Continuation] = [:]

    /// The key of the next ``transcriptUpdates()`` stream.
    var nextObserverKey = 0

    /// The token usage of all generation calls that ended, summed: what
    /// ``usageTokenCounts()`` reports.
    var usage = (input: 0, output: 0)

    /// The context that the generation call in flight was fed, in tokens:
    /// the transcript when the call started.
    var callInputTokens = 0

    /// The context that the entries hold now, in tokens.
    ///
    /// The count is the count of the scripted slot: one token for each
    /// character that the model reads (``CharacterCountTokenCounter``). The
    /// context breakdown of a scripted session counts with the same counter,
    /// so its parts give the same total. The window that Router divides this
    /// count by is the window of the stub model, ``StubMetadata/window``
    /// (131,072 tokens).
    var contextTokens: Int {
      entries.reduce(0) { $0 + CharacterCountTokenCounter.content(of: $1).count }
    }

    /// Starts a generation call: the call is fed the whole transcript now.
    mutating func startCall() {
      callInputTokens = contextTokens
    }

    /// Ends the generation call in flight, and adds its usage: the context
    /// that it was fed, and the context that it added.
    ///
    /// Router reads the change of the summed usage at the open of a tool
    /// call and at the end of an attempt, and reports it as one
    /// `generationCall`. Each call thus gives one report, as a live model
    /// call does.
    mutating func endCall() {
      usage.input += callInputTokens
      usage.output += max(contextTokens - callInputTokens, 0)
    }
  }

  /// The `.reasoning` entry that the reasoning steps of one pass make
  /// longer: its place in the entries, its stable id, and its text.
  private struct LiveReasoning {
    /// The index of the entry in ``SynthesizedTranscript/entries``.
    let index: Int

    /// The id of the entry. It stays the same while the text grows, as
    /// the id of a live SDK entry does.
    let id: String

    /// The text of the entry so far.
    var text: String
  }

  /// The synthesized transcript, guarded for the sync
  /// `transcriptEntries()` read against the async playback append.
  private let synthesized = Mutex(SynthesizedTranscript())

  /// The playbook that gives the steps of each generating call.
  private let playbook: ScriptedPlaybook

  /// The tools the session was handed; `toolCall` steps invoke them.
  private let tools: [any Tool]

  /// The session instructions the leading `.instructions` entry
  /// carries, or `nil` when the session was made without any.
  private let instructions: String?

  /// The observer of this backend, or `nil` when no test observes it.
  /// Each fork and each replaced transcript has the same observer.
  private let observer: (any ScriptedBackendObserver)?

  /// The reasoning effort levels of the scripted model (D218). Each fork
  /// and each replaced transcript has the same levels. A Router session
  /// over this backend takes its level from them.
  public let reasoningEffortLevels: ReasoningEffortLevels

  /// Creates a backend that plays `playbook` against `tools`.
  ///
  /// - Parameters:
  ///   - playbook: The playbook that gives the steps of each call.
  ///   - tools: The tools `toolCall` steps invoke.
  ///   - instructions: The session instructions the leading
  ///     `.instructions` entry carries, or `nil` for none.
  ///   - seededEntries: The transcript a restored session starts from,
  ///     in place of a fresh leading `.instructions` entry. Empty for
  ///     a fresh session.
  ///   - observer: The observer of the backend, or `nil` (the default)
  ///     to observe nothing and to play each call directly.
  ///   - reasoningEffortLevels: The reasoning effort levels of the scripted
  ///     model. The default is `ReasoningEffortLevels.unsupported`: a model
  ///     with no levels.
  public init(
    playbook: ScriptedPlaybook,
    tools: [any Tool],
    instructions: String? = nil,
    seededEntries: [Transcript.Entry] = [],
    observer: (any ScriptedBackendObserver)? = nil,
    reasoningEffortLevels: ReasoningEffortLevels = .unsupported
  ) {
    observer?.backendMade()
    self.playbook = playbook
    self.tools = tools
    self.instructions = instructions
    self.observer = observer
    self.reasoningEffortLevels = reasoningEffortLevels
    let opening =
      seededEntries.isEmpty
      ? [Self.instructionsEntry(instructions: instructions, tools: tools)]
      : seededEntries
    let seededCalls = Self.toolCallCount(in: seededEntries)
    synthesized.withLock { state in
      state.entries = opening
      state.playedToolCallCount = seededCalls
    }
  }

  /// The number of tool calls in the `.toolCalls` entries of `entries`.
  ///
  /// A backend that continues a transcript counts its calls from this
  /// number, so the id of each call stays different from the ids of the
  /// calls that the transcript holds.
  ///
  /// - Parameter entries: The entries to read.
  /// - Returns: The number of tool calls.
  private static func toolCallCount(in entries: [Transcript.Entry]) -> Int {
    entries.reduce(0) { count, entry in
      guard case .toolCalls(let calls) = entry else { return count }
      return count + calls.count
    }
  }

  /// Plays one pass of the script for `prompt`.
  ///
  /// - Parameters:
  ///   - prompt: The prompt the pass answers.
  ///   - maxTokens: The token ceiling, which the script ignores.
  /// - Returns: The text that the pass played.
  /// - Throws: What the play throws, for example a step that fails.
  public func respond(to prompt: String, maxTokens: Int?) async throws -> String {
    try await playPass(prompt: prompt) { _ in }
  }

  /// Plays one pass of the script for `prompt`. The script has no sampler,
  /// so the grammar does not restrict the answer.
  ///
  /// - Parameters:
  ///   - prompt: The prompt the pass answers.
  ///   - grammar: The grammar of the answer, which the script ignores.
  ///   - maxTokens: The token ceiling, which the script ignores.
  /// - Returns: The text that the pass played.
  /// - Throws: What the play throws, for example a step that fails.
  public func respond(
    to prompt: String, following grammar: Grammar, maxTokens: Int?
  ) async throws -> String {
    try await respond(to: prompt, maxTokens: maxTokens)
  }

  /// Plays one pass of the script for `prompt`, and streams the text of the
  /// pass as it plays.
  ///
  /// - Parameters:
  ///   - prompt: The prompt the pass answers.
  ///   - maxTokens: The token ceiling, which the script ignores.
  /// - Returns: A stream of the text chunks of the pass. It ends with the
  ///   error of a play that throws.
  public func streamResponse(to prompt: String, maxTokens: Int?) -> AsyncThrowingStream<
    String, Error
  > {
    AsyncThrowingStream { continuation in
      let playback = Task {
        do {
          _ = try await playPass(prompt: prompt) { continuation.yield($0) }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in playback.cancel() }
    }
  }

  /// Plays one pass of the script for `prompt`, and streams its text as fragments. Each fragment
  /// also carries each reasoning entry of the pass whose text changed since the fragment before
  /// (``ResponseFragment/reasoning``), as the snapshot of a live SDK call does. Thus Router sends
  /// a thought before the text that comes after it in the pass: a thought shows where it starts
  /// (Testudo ^ras4xe9). The reasoning reaches the transcript before the text of a later step,
  /// so the order does not depend on the timing of the transcript stream.
  ///
  /// - Parameters:
  ///   - prompt: The prompt the pass answers.
  ///   - maxTokens: The token ceiling, which the script ignores.
  /// - Returns: A stream of the fragments of the pass. It ends with the error of a play that
  ///   throws.
  public func streamResponseFragments(to prompt: String, maxTokens: Int?)
    -> AsyncThrowingStream<ResponseFragment, Error>
  {
    AsyncThrowingStream { continuation in
      let playback = Task {
        var reported: [String: Int] = [:]
        do {
          _ = try await playPass(prompt: prompt) { delta in
            let changed = self.passReasoning().filter { reported[$0.entryId] != $0.text.utf8.count }
            for entry in changed {
              reported[entry.entryId] = entry.text.utf8.count
            }
            continuation.yield(ResponseFragment(text: delta, reasoning: changed))
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in playback.cancel() }
    }
  }

  /// The reasoning entries of the pass in flight: each `.reasoning` entry after the last
  /// `.prompt` entry, with all of its text so far, in transcript order.
  ///
  /// - Returns: The entries.
  private func passReasoning() -> [InFlightReasoning] {
    synthesized.withLock { state in
      let start = state.entries.lastIndex { entry in
        if case .prompt = entry { return true }
        return false
      } ?? -1
      return state.entries.dropFirst(start + 1).compactMap { entry -> InFlightReasoning? in
        guard case .reasoning(let reasoning) = entry else { return nil }
        let text = reasoning.segments.compactMap { segment -> String? in
          guard case .text(let text) = segment else { return nil }
          return text.content
        }.joined(separator: "\n")
        return InFlightReasoning(entryId: reasoning.id, text: text)
      }
    }
  }

  /// Makes a fork that starts from the entries of this backend now.
  ///
  /// - Returns: A new backend with a sibling of the playbook.
  public func makeFork() -> any LanguageModelSessionBackend {
    makeSibling(seededEntries: transcriptEntries())
  }

  /// Makes a backend that continues from `transcript`, not from this
  /// backend's own entries.
  ///
  /// Router calls this after a compaction fold, with the folded
  /// transcript. The protocol default ignores `transcript` and forks, so
  /// without this override a fold never reaches the transcript that a
  /// scripted session reports.
  ///
  /// - Parameter transcript: The transcript the new backend starts from.
  /// - Returns: A backend with a sibling of this playbook, these tools and `transcript`.
  public func replacingTranscript(_ transcript: Transcript) -> any LanguageModelSessionBackend {
    makeSibling(seededEntries: Array(transcript))
  }

  /// Makes a backend with a sibling of this playbook, these tools, this
  /// observer and these reasoning effort levels, that starts from
  /// `seededEntries`. A fork and a replaced transcript thus take the model
  /// lock of the same observer.
  ///
  /// - Parameter seededEntries: The transcript the new backend starts from.
  /// - Returns: The new backend.
  private func makeSibling(seededEntries: [Transcript.Entry]) -> ScriptedSessionBackend {
    Self.makeSibling(
      of: playbook,
      tools: tools,
      instructions: instructions,
      seededEntries: seededEntries,
      observer: observer,
      reasoningEffortLevels: reasoningEffortLevels)
  }

  /// Tells the observer the reasoning effort level of the next calls
  /// (D218). The Router session calls it before each submission attempt.
  /// The scripted model plays the same steps at each level.
  ///
  /// - Parameter level: The level of the session, or `nil` for no level.
  public func useReasoningEffort(_ level: String?) {
    observer?.reasoningEffortWillApply(level)
  }

  /// Makes a backend over a sibling of `playbook` that continues the
  /// script of `seededEntries`. This is the one place that builds a sibling
  /// backend, for a fork, a replaced transcript and a container session,
  /// fresh or restored.
  ///
  /// - Parameters:
  ///   - playbook: The playbook to take a sibling of.
  ///   - tools: The tools `toolCall` steps invoke.
  ///   - instructions: The session instructions, or `nil` for none.
  ///   - seededEntries: The transcript the new backend starts from, or
  ///     empty for a fresh session.
  ///   - observer: The observer of the new backend, or `nil` for none.
  ///   - reasoningEffortLevels: The reasoning effort levels of the scripted
  ///     model.
  /// - Returns: The new backend.
  static func makeSibling(
    of playbook: ScriptedPlaybook,
    tools: [any Tool],
    instructions: String?,
    seededEntries: [Transcript.Entry],
    observer: (any ScriptedBackendObserver)?,
    reasoningEffortLevels: ReasoningEffortLevels
  ) -> ScriptedSessionBackend {
    ScriptedSessionBackend(
      playbook: playbook.makeSibling(continuing: seededEntries),
      tools: tools,
      instructions: instructions,
      seededEntries: seededEntries,
      observer: observer,
      reasoningEffortLevels: reasoningEffortLevels)
  }

  deinit {
    observer?.backendReleased()
  }

  /// The transcript entries of the backend now.
  ///
  /// - Returns: The opening entry and the entries that the played passes
  ///   appended.
  public func transcriptEntries() -> [Transcript.Entry] {
    // The SDK entries the played tool calls appended. Router's
    // transcript diff reads them and derives the `toolCall` and
    // `toolStatus` session events, the way it does for a real
    // model session.
    synthesized.withLock { $0.entries }
  }

  /// The transcript of this backend now, and again after each change of
  /// it, while the stream is read (task ^k51h6bb).
  ///
  /// Router's repetition watch reads this stream while a call is in
  /// flight. A backend that keeps the protocol default gives no value,
  /// and Router does not watch its calls. Values that come faster than
  /// the reader reads merge into the newest one, as the contract permits.
  ///
  /// - Returns: The stream of the transcript.
  public func transcriptUpdates() -> AsyncStream<[Transcript.Entry]> {
    let (stream, continuation) = AsyncStream<[Transcript.Entry]>.makeStream(
      bufferingPolicy: .bufferingNewest(1))
    let key = synthesized.withLock { state in
      let key = state.nextObserverKey
      state.nextObserverKey += 1
      state.observers[key] = continuation
      // This yield under the lock is safe: the stream is new, thus no
      // reader waits on it and no `onTermination` handler is set yet.
      // The yield only keeps the value in the buffer. It keeps the
      // first value and the later changes in order.
      continuation.yield(state.entries)
      return key
    }
    continuation.onTermination = { [weak self] _ in
      self?.observer?.updateStreamEnded()
      self?.synthesized.withLock { state in
        _ = state.observers.removeValue(forKey: key)
      }
    }
    return stream
  }

  /// The token usage of all generation calls of this backend that ended,
  /// summed, as a live backend reports it.
  ///
  /// A pass makes one generation call for each tool call that it plays, and
  /// one more call that ends the pass. Each call adds the context that it
  /// was fed and the context that it added (task ^0hvt6rr). Router reads the
  /// change at each call end, so a scripted turn has a measured context and
  /// sends a `usage_update`.
  ///
  /// - Returns: The summed input and output tokens.
  public func usageTokenCounts() -> (input: Int, output: Int)? {
    synthesized.withLock { $0.usage }
  }

  /// Plays one whole pass: records the prompt, appends the pass's
  /// `.prompt` entry, plays the script, and appends the pass's
  /// `.response` entry.
  ///
  /// A play that throws appends no `.response` entry, because a real
  /// model session records none for a pass that never answered.
  ///
  /// With an observer that gives a turn, the play first waits for the model
  /// lock of the observer. The play holds the model from its start to its
  /// end, also when the play throws, and it leaves the model for each tool
  /// body.
  ///
  /// - Parameters:
  ///   - prompt: The prompt the pass answers.
  ///   - yield: Receives each text delta, in order.
  /// - Returns: The answer text, the deltas joined in order.
  /// - Throws: `CancellationError` when the task is cancelled while the
  ///   pass waits for the model, or whatever
  ///   ``play(_:prompt:turn:yield:)`` throws.
  private func playPass(prompt: String, yield: (String) -> Void) async throws -> String {
    let turn = try await observer?.passWillStart(prompt: prompt, transcript: transcriptEntries())
    defer { turn?.end() }
    appendPromptEntry(prompt: prompt)
    var text = ""
    func emit(_ delta: String) {
      text += delta
      yield(delta)
    }
    if ScriptedElicitation.answerAction(inPrompt: prompt) != nil || ScriptedElicitation.isPending(output: prompt),
      let rest = playbook.takeHeldRest()
    {
      // The answer to the question of a step starts this pass (the answer is mail). The call of the
      // question answered pending, so the steps after the question were held. This pass plays them,
      // or ends with the text of the refusal. The run of the call settles by itself: no pass holds it.
      switch ScriptedElicitation.answerAction(inPrompt: prompt) {
      case .some("accept"):
        _ = try await play(rest, prompt: prompt, turn: turn, yield: { emit($0) })
      case .some(let action):
        emit((ScriptedElicitation.Refusal(rawValue: action) ?? .cancel).text)
      case .none:
        // No answer yet: the steps stay held for the pass of the answer.
        playbook.hold(rest: rest)
      }
    } else {
      _ = try await play(playbook.steps(forPrompt: prompt), prompt: prompt, turn: turn, yield: { emit($0) })
    }
    appendResponseEntry(text: text)
    return text
  }

  /// The leading `.instructions` entry of a fresh scripted session:
  /// the instructions text, and one tool definition per handed tool.
  ///
  /// The entry is made once, in `init`, and never rewritten. Its
  /// stability across passes is what task ^jz016kq proves.
  ///
  /// - Parameters:
  ///   - instructions: The instructions text, or `nil` for none.
  ///   - tools: The tools the session was handed.
  /// - Returns: The entry.
  private static func instructionsEntry(
    instructions: String?, tools: [any Tool]
  ) -> Transcript.Entry {
    let segments: [Transcript.Segment] =
      instructions.map { [.text(Transcript.TextSegment(content: $0))] } ?? []
    return .instructions(
      Transcript.Instructions(
        segments: segments,
        toolDefinitions: tools.map { Transcript.ToolDefinition(tool: $0) }))
  }

  /// Appends the `.prompt` entry of one pass, and starts the first
  /// generation call of the pass.
  ///
  /// - Parameter prompt: The prompt the pass answers.
  private func appendPromptEntry(prompt: String) {
    let entry = Transcript.Entry.prompt(
      Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: prompt))]))
    changeTranscript { state in
      state.entries.append(entry)
      state.liveReasoning = nil
      state.startCall()
    }
  }

  /// Changes the synthesized transcript with `change`, and gives the
  /// changed entries to each open ``transcriptUpdates()`` stream.
  ///
  /// The delivery occurs after the lock is released (task ^05rmb1p). A
  /// yield can resume a reader task, and the runtime then takes the status
  /// lock of that task. A cancel of that reader holds the same status lock
  /// while it runs the `onTermination` handler of the stream, and that
  /// handler takes the lock of the transcript. A yield under the lock thus
  /// stops both threads.
  ///
  /// The passes of one backend run one at a time, thus the changes come
  /// from one task, in order, and each delivery goes out before the next
  /// change.
  ///
  /// - Parameter change: The change to make, under the lock.
  /// - Returns: What `change` returns.
  private func changeTranscript<Result: Sendable>(
    _ change: (inout SynthesizedTranscript) -> Result
  ) -> Result {
    let (result, entries, observers) = synthesized.withLock { state in
      (change(&state), state.entries, Array(state.observers.values))
    }
    observer?.transcriptWillDeliver()
    for observer in observers {
      observer.yield(entries)
    }
    return result
  }

  /// Adds `text` to the `.reasoning` entry of the pass in flight, and
  /// makes that entry when the pass has none yet.
  ///
  /// - Parameter text: The reasoning text to add.
  private func appendReasoning(_ text: String) {
    changeTranscript { state in
      var reasoning =
        state.liveReasoning
        ?? LiveReasoning(index: state.entries.count, id: UUID().uuidString, text: "")
      reasoning.text += text
      let entry = Transcript.Entry.reasoning(
        Transcript.Reasoning(
          id: reasoning.id,
          segments: [.text(Transcript.TextSegment(content: reasoning.text))],
          signature: nil))
      if state.entries.indices.contains(reasoning.index) {
        state.entries[reasoning.index] = entry
      } else {
        state.entries.append(entry)
      }
      state.liveReasoning = reasoning
    }
  }

  /// Appends the `.response` entry that closes one pass, and ends the last
  /// generation call of the pass.
  ///
  /// - Parameter text: The answer text the play produced.
  private func appendResponseEntry(text: String) {
    let entry = Transcript.Entry.response(
      Transcript.Response(segments: [.text(Transcript.TextSegment(content: text))]))
    changeTranscript { state in
      state.entries.append(entry)
      state.endCall()
    }
  }

  /// Plays `steps`: yields each delta, invokes each scripted tool call,
  /// plays the steps of each ``ScriptedPassStep/onPrompt(containing:play:)``
  /// whose marker `prompt` contains, and stops at the pass end.
  ///
  /// The play checks for a cancel before each step, and stops there.
  ///
  /// - Parameters:
  ///   - steps: The steps to play, in order.
  ///   - prompt: The prompt the pass answers.
  ///   - turn: The hold of the model by the pass, or `nil` for a pass
  ///     that takes no model lock.
  ///   - yield: Receives each text delta, in order.
  /// - Returns: `true` when an ``ScriptedPassStep/endPass`` step ended
  ///   the play, and `false` when the play ran out of steps.
  /// - Throws: `CancellationError` when the task is cancelled before a
  ///   step, ``ScriptedModelError/unknownTool(_:)`` for a tool the
  ///   session was not handed, or the invoked tool's own error.
  private func play(
    _ steps: [ScriptedPassStep], prompt: String, turn: (any ScriptedPassTurn)?,
    yield: (String) -> Void
  ) async throws -> Bool {
    for (index, step) in steps.enumerated() {
      // Router stops a model call at a tool result with a cancel of its
      // task, and continues the answer on a new backend (task ^ptasrrj).
      // This backend must then play no more steps. If it plays the next
      // step, that step plays two times, or the new backend skips it.
      try Task.checkCancellation()
      switch step {
      case .textDelta(let text):
        yield(text)
      case .reasoning(let text):
        appendReasoning(text)
      case .toolCall(let name, let argumentsJSON):
        try await invokeTool(named: name, argumentsJSON: argumentsJSON, turn: turn)
      case .toolCallFromFile(let name, let path):
        try await ScriptedGate.wait(atPath: path)
        let argumentsJSON = try String(contentsOfFile: path, encoding: .utf8)
        try await invokeTool(named: name, argumentsJSON: argumentsJSON, turn: turn)
      case .elicit, .permission:
        if let arguments = try Self.questionArguments(of: step) {
          switch try await askUser(runCodeArguments: arguments, turn: turn, yield: yield) {
          case .answered:
            break
          case .refused:
            return true
          case .pending:
            // The call answered pending: the pass ends here, and the run of the result mail plays
            // the steps after the question.
            playbook.hold(rest: Array(steps[(index + 1)...]))
            return true
          }
        }
      case .fail(let failure):
        throw failure.error
      case .hold:
        try await Self.holdUntilCancelled()
      case .holdUntilReleased(let hold):
        try await hold.waitForRelease()
      case .gate(let path):
        try await ScriptedGate.wait(atPath: path)
      case .writeFile(let path, let text):
        try Self.write(text: text, toFileAt: path)
      case .onPrompt(let marker, let branch):
        if prompt.contains(marker), try await play(branch, prompt: prompt, turn: turn, yield: yield)
        {
          // A question inside the branch holds the steps of the branch after it. The steps after
          // the branch follow them.
          if let held = playbook.takeHeldRest() {
            playbook.hold(rest: held + Array(steps[(index + 1)...]))
          }
          return true
        }
      case .endPass:
        return true
      }
    }
    return false
  }

  /// The arguments of the `runCode` call of a question step.
  ///
  /// - Parameter step: An ``ScriptedPassStep/elicit(message:)`` or
  ///   ``ScriptedPassStep/permission(title:)`` step.
  /// - Returns: The arguments, as JSON, or `nil` for any other step.
  /// - Throws: The encoding error.
  private static func questionArguments(of step: ScriptedPassStep) throws -> String? {
    switch step {
    case .elicit(let message): try ScriptedElicitation.runCodeArguments(asking: message)
    case .permission(let title): try ScriptedPermission.runCodeArguments(asking: title)
    default: nil
    }
  }

  /// Plays one question step: the `runCode` call that asks the user, as
  /// ``ScriptedElicitation`` and ``ScriptedPermission`` describe it.
  ///
  /// - Parameters:
  ///   - runCodeArguments: The arguments of the `runCode` call that asks.
  ///   - turn: The hold of the model by the pass, or `nil` for a pass
  ///     that takes no model lock.
  ///   - yield: Receives the text that ends a pass whose question got no
  ///     answer.
  /// - Returns: ``QuestionEnd/refused`` when the question got no answer, also
  ///   when the call failed: the text of the refusal was then yielded, and the
  ///   pass must end. ``QuestionEnd/pending`` when the call answered pending:
  ///   the pass ends, and the answer comes later as mail.
  ///   ``QuestionEnd/answered`` when the user answered.
  /// - Throws: What ``invokeTool(named:argumentsJSON:turn:)`` throws.
  private func askUser(
    runCodeArguments: String, turn: (any ScriptedPassTurn)?, yield: (String) -> Void
  ) async throws -> QuestionEnd {
    let output = try await invokeTool(
      named: NoOpToolCall.runCodeToolName, argumentsJSON: runCodeArguments, turn: turn)
    let text = String(describing: output)
    if ScriptedElicitation.isPending(output: text) {
      return .pending
    }
    guard let refusal = ScriptedElicitation.refusal(inOutput: text) else {
      return .answered
    }
    yield(refusal.text)
    return .refused
  }

  /// How the call of a question step ended.
  private enum QuestionEnd {
    /// The user answered, and the pass goes on.
    case answered

    /// The question got no answer: the text of the refusal was yielded, and the pass ends.
    case refused

    /// The call answered pending: the answer comes later as mail.
    case pending
  }

  /// Suspends until the surrounding task is cancelled, then throws
  /// `CancellationError`. A never-yielding stream carries the wait, so
  /// only a cancellation ends the iteration.
  private static func holdUntilCancelled() async throws {
    let (stream, continuation) = AsyncStream<Never>.makeStream()
    for await _ in stream {}
    withExtendedLifetime(continuation) {}
    try Task.checkCancellation()
  }

  /// Writes `text` to the file at `path`.
  ///
  /// The handle is opened for UPDATING, thus `O_RDWR`. A named pipe
  /// opened that way never waits for the other end, so a step that
  /// releases a held run through a pipe cannot hang the pass, and the
  /// close is still the only writer's close, thus the reading run sees
  /// the end of the stream. A path that holds no file yet is made.
  ///
  /// - Parameters:
  ///   - text: The text to write.
  ///   - path: The file to write it to.
  /// - Throws: The write error.
  private static func write(text: String, toFileAt path: String) throws {
    guard let handle = FileHandle(forUpdatingAtPath: path) else {
      try text.write(toFile: path, atomically: true, encoding: .utf8)
      return
    }
    try handle.write(contentsOf: Data(text.utf8))
    try handle.close()
  }

  /// Invokes the handed tool `name` with the fixed arguments, and
  /// appends the SDK transcript entries a real model session records
  /// around a tool call: `.toolCalls` before the invocation, and
  /// `.toolOutput` after it. Router's transcript diff derives the
  /// `toolCall` and `toolStatus` session events from them.
  ///
  /// The tool body runs with no model lock: the pass leaves the model
  /// before the body, and waits for it again after the body.
  ///
  /// A task that is cancelled during the body appends no `.toolOutput`
  /// entry, as a real model session whose call stopped records none.
  ///
  /// - Parameters:
  ///   - name: The name of the tool to invoke.
  ///   - argumentsJSON: The fixed arguments, as JSON.
  ///   - turn: The hold of the model by the pass, or `nil` for a pass
  ///     that takes no model lock.
  /// - Returns: The value the tool returned.
  /// - Throws: ``ScriptedModelError/unknownTool(_:)`` when no handed
  ///   tool has `name`, `CancellationError` when the task is cancelled
  ///   during the body or while the pass waits for the model again, or
  ///   the tool's own error.
  @discardableResult
  private func invokeTool(
    named name: String, argumentsJSON: String, turn: (any ScriptedPassTurn)?
  ) async throws -> Any {
    guard let tool = tools.first(where: { $0.name == name }) else {
      throw ScriptedModelError.unknownTool(name)
    }
    let content = try GeneratedContent(json: argumentsJSON)
    let callId = appendToolCallsEntry(name: name, arguments: content)
    turn?.leave()
    // A call whose arguments do not validate gets the coded refusal as its
    // answer, as a real model does: the turn goes on.
    let output = try await ToolInvoker.answer(tool, content: content)
    // A cancel in the tool body is a stop of the model call, as Router
    // does at a compaction stop. A real model session then records no
    // output of the call. Router adds the result itself to the transcript
    // that the next backend starts from (task ^ptasrrj).
    try Task.checkCancellation()
    try await turn?.takeAgain()
    appendToolOutputEntry(callId: callId, name: name, output: output)
    return output
  }

  /// Appends the `.toolCalls` entry of one played call and mints the
  /// call's deterministic id. The entry ends the generation call that asked
  /// for the tool, before the tool body runs, as Router reads the usage at
  /// the open of the tool call.
  ///
  /// - Parameters:
  ///   - name: The invoked tool's name.
  ///   - arguments: The call's arguments.
  /// - Returns: The minted scripted call id.
  private func appendToolCallsEntry(name: String, arguments: GeneratedContent) -> String {
    changeTranscript { state in
      state.playedToolCallCount += 1
      let callId = Self.scriptedCallIdPrefix + String(state.playedToolCallCount)
      state.entries.append(
        .toolCalls(
          Transcript.ToolCalls(
            id: callId + "-batch",
            [Transcript.ToolCall(id: callId, toolName: name, arguments: arguments)])))
      state.endCall()
      return callId
    }
  }

  /// Appends the `.toolOutput` entry that answers one played call, and
  /// starts the generation call that reads the output.
  ///
  /// The output rides as a structured segment when the value converts
  /// to `GeneratedContent` — every session-tool output is a `String`,
  /// which does — so the projection's `rawOutput` reads the real
  /// value. Any other output degrades to a text segment.
  ///
  /// - Parameters:
  ///   - callId: The scripted call id the output answers.
  ///   - name: The invoked tool's name.
  ///   - output: The value the tool returned.
  private func appendToolOutputEntry(callId: String, name: String, output: Any) {
    let segment: Transcript.Segment
    if let convertible = output as? any ConvertibleToGeneratedContent {
      segment = .structure(
        Transcript.StructuredSegment(
          id: callId + "-output",
          schemaName: Self.outputSchemaName,
          content: convertible.generatedContent))
    } else {
      segment = .text(Transcript.TextSegment(content: String(describing: output)))
    }
    changeTranscript { state in
      state.entries.append(
        .toolOutput(
          Transcript.ToolOutput(id: callId, toolName: name, segments: [segment])))
      state.startCall()
    }
  }
}

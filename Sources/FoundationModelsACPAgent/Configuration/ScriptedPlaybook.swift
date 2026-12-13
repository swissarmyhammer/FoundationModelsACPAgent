import Foundation
import FoundationModels
import FoundationModelsExtras
import FoundationModelsRouter
import Synchronization

// MARK: - The playbook of a scripted backend
//
// A scripted backend asks its playbook for the steps of each model call.
// There are two plans:
//
// - One script that every call plays from the start. The in-process tests
//   use it.
// - A ``ScriptedStubScript`` of sessions. The session of a backend is
//   chosen by its first prompt, and its passes play in order. The
//   `ACP_AGENT_STUB_SCRIPT` stub path of the `acp-agent` binary uses it.

/// Gives the steps of each model call of one scripted backend.
///
/// A class, because the plan of sessions keeps the progress of its backend:
/// the session that its first prompt chose, and the passes that played.
public final class ScriptedPlaybook: Sendable {
  /// What the playbook plays.
  private enum Plan: Sendable {
    /// The same steps at every call.
    case everyPass([ScriptedPassStep])

    /// The sessions of a script, chosen by the first prompt.
    case sessions(ScriptedStubScript)
  }

  /// The progress of a playbook of sessions.
  private struct Progress {
    /// The passes of the chosen session, or `nil` before the first
    /// call. An empty list is a session that no entry matched: it
    /// echoes.
    var passes: [[ScriptedPassStep]]?

    /// The index of the next pass to play.
    var nextPass = 0

    /// The steps of the pass at ``nextPass`` that did not play yet, or
    /// `nil` to play that pass from its start. The next call plays these
    /// steps in place of the pass.
    var openPassRest: [ScriptedPassStep]?

    /// The progress of a new backend: no session is chosen yet.
    init() {}

    /// The progress of a playbook of sessions that continues `entries`.
    ///
    /// - Parameters:
    ///   - entries: The transcript that a new backend starts from.
    ///   - script: The script that holds the sessions.
    init(continuing entries: [Transcript.Entry], of script: ScriptedStubScript) {
      guard let firstPrompt = entries.first(where: Self.isPrompt) else { return }
      let promptText = CharacterCountTokenCounter.content(of: firstPrompt)
      let passes = script.passes(forFirstPrompt: promptText) ?? []
      self.passes = passes
      nextPass = entries.count(where: Self.isEndedPass)
      if passes.indices.contains(nextPass) {
        openPassRest = Self.rest(of: passes[nextPass], openIn: entries)
      }
    }

    /// The steps of `pass` that did not play yet, when `pass` is the open
    /// pass of `entries` and some of its tool calls played.
    ///
    /// The open pass is the entries after the last pass that ended. Router
    /// can stop it at a tool result and continue it on a new backend with a
    /// continuation prompt, one time or more. Its first `.prompt` entry is
    /// the prompt that the pass answers, and each `.toolOutput` entry is a
    /// tool call of the pass that played.
    ///
    /// - Parameters:
    ///   - pass: The steps of the open pass.
    ///   - entries: The transcript that a new backend starts from.
    /// - Returns: The steps after the last tool call that played, or `nil`
    ///   when no tool call of the open pass played.
    private static func rest(
      of pass: [ScriptedPassStep], openIn entries: [Transcript.Entry]
    ) -> [ScriptedPassStep]? {
      let openStart = entries.lastIndex(where: isEndedPass).map { $0 + 1 } ?? entries.startIndex
      let openEntries = entries[openStart...]
      let playedCalls = openEntries.count(where: isToolOutput)
      guard playedCalls > 0, let openPrompt = openEntries.first(where: isPrompt) else { return nil }
      let steps = ScriptedPassStep.resolved(
        pass, forPrompt: CharacterCountTokenCounter.content(of: openPrompt))
      return ScriptedPassStep.remaining(steps, afterToolCalls: playedCalls)
    }

    /// Whether `entry` is a `.toolOutput` entry.
    ///
    /// - Parameter entry: The entry.
    /// - Returns: `true` for a `.toolOutput` entry.
    private static func isToolOutput(_ entry: Transcript.Entry) -> Bool {
      if case .toolOutput = entry { return true }
      return false
    }

    /// Whether `entry` is a `.prompt` entry.
    ///
    /// - Parameter entry: The entry.
    /// - Returns: `true` for a `.prompt` entry.
    private static func isPrompt(_ entry: Transcript.Entry) -> Bool {
      if case .prompt = entry { return true }
      return false
    }

    /// Whether `entry` is the `.response` entry of a pass that ended.
    ///
    /// A scripted pass that ends writes a `.response` entry with one text
    /// segment. Router records a `.response` entry with no segments for a
    /// pass that did not answer, for example a pass that the stop of the
    /// process interrupted. That pass did not end.
    ///
    /// - Parameter entry: The entry.
    /// - Returns: `true` for a `.response` entry that has segments.
    private static func isEndedPass(_ entry: Transcript.Entry) -> Bool {
      if case .response(let response) = entry { return !response.segments.isEmpty }
      return false
    }
  }

  /// The plan.
  private let plan: Plan

  /// The progress, under one lock. A playbook of one script never reads
  /// it.
  private let progress: Mutex<Progress>

  /// The steps after a question step whose call answered pending. The run of the result mail plays
  /// them (or ends with the refusal of the answer). Siblings share it: Router can continue the
  /// session on a new backend between the question and its answer.
  private let heldRest: HeldRest

  /// The steps held for the answer of a question, under one lock. A class, so that siblings share it.
  private final class HeldRest: Sendable {
    /// The held steps, or `nil`.
    let steps = Mutex<[ScriptedPassStep]?>(nil)
  }

  /// Makes a playbook of a plan.
  ///
  /// - Parameters:
  ///   - plan: The plan.
  ///   - progress: The progress to start from. The default is the
  ///     progress of a new backend.
  private init(
    plan: Plan, progress: Progress = Progress(), heldRest: HeldRest = HeldRest()
  ) {
    self.plan = plan
    self.progress = Mutex(progress)
    self.heldRest = heldRest
  }

  /// Keeps the steps that follow a question whose call answered pending, for the run of the result.
  ///
  /// - Parameter steps: The steps after the question, in order.
  func hold(rest steps: [ScriptedPassStep]) {
    heldRest.steps.withLock { $0 = steps }
  }

  /// Takes the steps that ``hold(rest:)`` kept, one time.
  ///
  /// - Returns: The steps, or `nil` when no question waits for its answer.
  func takeHeldRest() -> [ScriptedPassStep]? {
    heldRest.steps.withLock { held in
      defer { held = nil }
      return held
    }
  }

  /// Makes a playbook that plays `steps` from the start at every call.
  ///
  /// - Parameter steps: The steps of each call.
  /// - Returns: The playbook.
  public static func everyPass(_ steps: [ScriptedPassStep]) -> ScriptedPlaybook {
    ScriptedPlaybook(plan: .everyPass(steps))
  }

  /// Makes a playbook of the sessions of `script`. The first prompt of the
  /// backend chooses the session. Its passes play in order, one for each
  /// call. After the last pass, and for a prompt that no session matches,
  /// each call echoes the prompt.
  ///
  /// - Parameter script: The script that holds the sessions.
  /// - Returns: The playbook.
  public static func sessions(_ script: ScriptedStubScript) -> ScriptedPlaybook {
    ScriptedPlaybook(plan: .sessions(script))
  }

  /// Makes the playbook of a new backend: a fresh one, a fork of this one,
  /// one that continues from a replaced transcript, or one that a restore
  /// makes after the process stopped.
  ///
  /// A playbook of sessions continues the script of `seededEntries`. The
  /// first `.prompt` entry chooses the session, and the passes that ended
  /// in the entries do not play again. A pass that did not end continues
  /// after its last tool call that played, for example a pass that Router
  /// stopped at a tool result to compact. A pass that did not end and has
  /// no tool call that played, for example a pass that the stop of the
  /// process interrupted at a gate before its first tool call, plays again
  /// from its start. Entries with no `.prompt` entry, and no entries, give
  /// a playbook that chooses by its own first prompt.
  ///
  /// - Parameter seededEntries: The transcript the new backend starts
  ///   from, or empty for a fresh backend.
  /// - Returns: The playbook of the new backend.
  func makeSibling(continuing seededEntries: [Transcript.Entry]) -> ScriptedPlaybook {
    switch plan {
    case .everyPass:
      self
    case .sessions(let script):
      ScriptedPlaybook(
        plan: .sessions(script), progress: Progress(continuing: seededEntries, of: script),
        heldRest: heldRest)
    }
  }

  /// The steps of the next model call.
  ///
  /// - Parameter prompt: The prompt of the call.
  /// - Returns: The steps to play.
  func steps(forPrompt prompt: String) -> [ScriptedPassStep] {
    switch plan {
    case .everyPass(let steps):
      return steps
    case .sessions(let script):
      return nextPass(of: script, prompt: prompt) ?? [.textDelta(prompt)]
    }
  }

  /// Takes the next pass of the session of the backend.
  ///
  /// - Parameters:
  ///   - script: The script that holds the sessions.
  ///   - prompt: The prompt of the call. At the first call it chooses the
  ///     session.
  /// - Returns: The pass, or `nil` when no pass is left, and for a session
  ///   that no entry matched.
  private func nextPass(of script: ScriptedStubScript, prompt: String) -> [ScriptedPassStep]? {
    progress.withLock { progress in
      let passes = progress.passes ?? script.passes(forFirstPrompt: prompt) ?? []
      progress.passes = passes
      guard progress.nextPass < passes.count else { return nil }
      defer {
        progress.nextPass += 1
        progress.openPassRest = nil
      }
      return progress.openPassRest ?? passes[progress.nextPass]
    }
  }
}

/// What a test observes of a scripted backend: its lifetime, each pass, and
/// the delivery of its transcript.
///
/// The library backend knows only this seam. The test support implements it
/// with the counters and the recorders of a test.
public protocol ScriptedBackendObserver: Sendable {
  /// A backend was made: a new one, a fork, or one over a replaced
  /// transcript.
  func backendMade()

  /// A backend was released.
  func backendReleased()

  /// A pass is about to play. The pass waits here for the model, if the
  /// observer owns a model lock.
  ///
  /// - Parameter prompt: The prompt the pass answers.
  /// - Returns: The turn that holds the model for the pass, or `nil` for
  ///   a pass that takes no model lock.
  /// - Throws: `CancellationError` when the task is cancelled while the
  ///   pass waits for the model.
  func passWillStart(prompt: String) async throws -> (any ScriptedPassTurn)?

  /// A pass is about to play, with the transcript that the pass reads: the entries before the
  /// pass. The prompt of the pass is not in it yet. A real model renders these entries and the
  /// prompt with its chat template before it answers, so an observer can check that render
  /// here, and throw the error of the template as a real model does.
  ///
  /// The default calls ``passWillStart(prompt:)``.
  ///
  /// - Parameters:
  ///   - prompt: The prompt the pass answers.
  ///   - transcript: The entries of the backend before the pass.
  /// - Returns: The turn that holds the model for the pass, or `nil`.
  /// - Throws: What ``passWillStart(prompt:)`` throws, or the error of a check.
  func passWillStart(prompt: String, transcript: [Transcript.Entry]) async throws
    -> (any ScriptedPassTurn)?

  /// The transcript changed. The open update streams do not have the
  /// change yet.
  func transcriptWillDeliver()

  /// An update stream of the transcript ended. The backend still has it.
  func updateStreamEnded()

  /// The Router session states the reasoning effort level of its next
  /// calls (D218, `LanguageModelSessionBackend.useReasoningEffort(_:)`).
  ///
  /// - Parameter level: The level of the session, or `nil` for no level.
  func reasoningEffortWillApply(_ level: String?)
}

extension ScriptedBackendObserver {
  /// Default ``reasoningEffortWillApply(_:)``: an observer that does not
  /// read the reasoning effort ignores it.
  ///
  /// - Parameter level: The level of the session. Unread.
  public func reasoningEffortWillApply(_ level: String?) {}

  /// Default ``passWillStart(prompt:transcript:)``: an observer that does not read the
  /// transcript gives ``passWillStart(prompt:)``.
  ///
  /// - Parameters:
  ///   - prompt: The prompt the pass answers.
  ///   - transcript: The entries of the backend before the pass. Unread.
  /// - Returns: The turn of ``passWillStart(prompt:)``.
  /// - Throws: What ``passWillStart(prompt:)`` throws.
  public func passWillStart(prompt: String, transcript: [Transcript.Entry]) async throws
    -> (any ScriptedPassTurn)?
  {
    try await passWillStart(prompt: prompt)
  }
}

/// The hold of the model by one pass. The pass leaves the model for each
/// tool body and takes it again after the body.
public protocol ScriptedPassTurn: Sendable {
  /// Leaves the model before a tool body.
  func leave()

  /// Waits for the model after a tool body, and takes it.
  ///
  /// - Throws: `CancellationError` when the task is cancelled first.
  func takeAgain() async throws

  /// Ends the pass: leaves the model when the pass holds it.
  func end()
}

/// A resident model whose every session plays a ``ScriptedPlaybook``.
///
/// All four factories are written out on purpose, like
/// ``EchoLLMContainer``: the public default of
/// `makeSession(instructions:tools:)` DROPS `tools`, and a scripted
/// tool call needs them.
public struct ScriptedLLMContainer: LoadedLLMContainer {
  /// The counter of a model with no tokenizer: one token per character.
  public var tokenCounter: any TokenCounter { CharacterCountTokenCounter() }

  /// The playbook each session starts from. Each session gets a sibling of
  /// it.
  public let playbook: ScriptedPlaybook

  /// The observer of each backend of this model, or `nil` to observe
  /// nothing.
  public let observer: (any ScriptedBackendObserver)?

  /// The reasoning effort levels of the scripted model (D218). Each backend
  /// of the container gives the same levels.
  public let reasoningEffortLevels: ReasoningEffortLevels

  /// Creates a container whose every session plays `playbook`.
  ///
  /// - Parameters:
  ///   - playbook: The playbook of each session.
  ///   - observer: The observer of each backend, or `nil` (the default)
  ///     to observe nothing.
  ///   - reasoningEffortLevels: The reasoning effort levels of the scripted
  ///     model. The default is `ReasoningEffortLevels.unsupported`: a model
  ///     with no levels.
  public init(
    playbook: ScriptedPlaybook, observer: (any ScriptedBackendObserver)? = nil,
    reasoningEffortLevels: ReasoningEffortLevels = .unsupported
  ) {
    self.playbook = playbook
    self.observer = observer
    self.reasoningEffortLevels = reasoningEffortLevels
  }

  /// Makes a scripted backend that plays a sibling of the playbook.
  ///
  /// - Parameter instructions: The session instructions, or `nil` for none.
  /// - Returns: A new scripted backend with no tools.
  public func makeSession(instructions: String?) -> any LanguageModelSessionBackend {
    makeBackend(tools: [], instructions: instructions)
  }

  /// Makes a scripted backend that plays a sibling of the playbook.
  ///
  /// - Parameters:
  ///   - instructions: The session instructions, or `nil` for none.
  ///   - tools: The tools that the played tool calls reach.
  /// - Returns: A new scripted backend.
  public func makeSession(
    instructions: String?, tools: [any Tool]
  ) -> any LanguageModelSessionBackend {
    makeBackend(tools: tools, instructions: instructions)
  }

  /// Makes a scripted backend that starts from the entries of `transcript`.
  ///
  /// - Parameter transcript: The transcript of the restored session.
  /// - Returns: A new scripted backend with no tools.
  public func makeSession(transcript: Transcript) -> any LanguageModelSessionBackend {
    makeBackend(tools: [], seededEntries: Array(transcript))
  }

  /// Makes a scripted backend that starts from the entries of `transcript`.
  ///
  /// - Parameters:
  ///   - transcript: The transcript of the restored session.
  ///   - tools: The tools that the played tool calls reach.
  /// - Returns: A new scripted backend.
  public func makeSession(
    transcript: Transcript, tools: [any Tool]
  ) -> any LanguageModelSessionBackend {
    makeBackend(tools: tools, seededEntries: Array(transcript))
  }

  /// Makes one backend of this container: a sibling of the playbook, this
  /// observer and these reasoning effort levels.
  ///
  /// - Parameters:
  ///   - tools: The tools of the session.
  ///   - instructions: The session instructions, or `nil` for none.
  ///   - seededEntries: The transcript a restored session starts from,
  ///     or empty for a fresh session.
  /// - Returns: The backend.
  private func makeBackend(
    tools: [any Tool], instructions: String? = nil, seededEntries: [Transcript.Entry] = []
  ) -> any LanguageModelSessionBackend {
    ScriptedSessionBackend.makeSibling(
      of: playbook,
      tools: tools,
      instructions: instructions,
      seededEntries: seededEntries,
      observer: observer,
      reasoningEffortLevels: reasoningEffortLevels)
  }
}

/// The wait of a ``ScriptedPassStep/gate(path:)`` step.
enum ScriptedGate {
  /// The time between two looks for a file that does not exist yet. A file
  /// that is not there has no event to wait on, thus the wait looks again.
  private static let lookInterval = Duration.milliseconds(lookIntervalMilliseconds)

  /// The length of ``lookInterval``, in milliseconds.
  private static let lookIntervalMilliseconds = 25

  /// Waits until the file at `path` exists, or until one byte can be read
  /// from the named pipe at `path`.
  ///
  /// - Parameter path: The path of the file or of the named pipe.
  /// - Throws: `CancellationError` when the task is cancelled while the
  ///   file does not exist.
  static func wait(atPath path: String) async throws {
    while true {
      try Task.checkCancellation()
      var info = stat()
      if stat(path, &info) == 0 {
        if (info.st_mode & S_IFMT) == S_IFIFO {
          await StubChunkGate(path: path).waitForNextChunk()
        }
        return
      }
      try await Task.sleep(for: lookInterval)
    }
  }
}

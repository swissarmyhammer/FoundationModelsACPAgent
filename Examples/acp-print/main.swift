import Foundation
import FoundationModelsACP
import FoundationModelsACPClient

/// # The `acp-print` example: a one-shot ACP client CLI.
///
/// One executable, one lesson: how a frontend drives an
/// ACP agent through `FoundationModelsACPClient`. The CLI takes one
/// prompt, spawns `acp-agent` over stdio, runs one turn, prints the
/// answer, and exits at the stop reason. It is the client-server interop
/// example for the two role packages.
///
/// This target links ONLY the client package and the wire — never this
/// package's library. Every byte crosses ACP into the spawned agent
/// process. A back-door import would break the interop proof.
///
/// stdout carries only the answer text. Logs and the stop reason go to
/// stderr. The exit code is 0 for `end_turn` and nonzero for a refusal,
/// a cancellation, or an error.

// MARK: - Constants

/// The name of the agent executable this CLI spawns when no `--agent` flag
/// names another. It stands beside this binary in the build products
/// directory.
let defaultAgentExecutableName = "acp-agent"

/// The one flag of this CLI: it names the agent executable to spawn, which
/// stands beside this binary too. A test that needs a deterministic model
/// across the process boundary gives the stub agent binary.
let agentFlag = "--agent"

/// The count of command-line arguments of an invocation with the default
/// agent: the binary path and the one positional prompt.
let argumentCountWithDefaultAgent = 2

/// The count of command-line arguments of an invocation with the agent flag:
/// the binary path, the flag, the name of the agent and the prompt.
let argumentCountWithNamedAgent = 4

/// The position of the agent flag in the command-line arguments.
let agentFlagIndex = 1

/// The position of the agent executable name in the command-line arguments
/// of an invocation with the agent flag.
let agentNameIndex = 2

/// The prompt is always the last command-line argument.
let promptIndexFromEnd = 1

/// The client name `initialize` reports to the agent.
let clientName = "acp-print"

/// The client version `initialize` reports to the agent.
let clientVersion = "1.0.0"

/// The client capabilities `initialize` reports to the agent: no
/// elicitation. This example has no UI that can answer a question, so the
/// agent opens a headless session, and a tool that asks gets cancel at once
/// (elicitation-plan task 6). ACPClient task 28 makes this an explicit
/// setting of the client later.
let clientCapabilities = ClientCapabilities()

// MARK: - stderr, and only stderr, for diagnostics

/// Writes one log line to stderr. stdout is for the answer text only.
///
/// - Parameter message: The line to write.
func logToStandardError(_ message: String) {
  FileHandle.standardError.write(Data((message + "\n").utf8))
}

// MARK: - The answer stream

/// One input of the answer stream: an update of the session, or the
/// `messageId` of the own prompt from the `session/prompt` response.
enum AnswerInput: Sendable {
  /// One `session/update` of the session.
  case update(SessionUpdate)

  /// The `messageId` of the own prompt.
  case ownMessage(MessageId)
}

/// Consumes the session's updates: writes each agent message chunk's text
/// to stdout as it arrives, and returns the stop reason of the first idle
/// state update after the `user_message` echo of the own prompt. An idle
/// means that the session has no prompt open any more, so the own prompt
/// ended too.
///
/// The response gives the `messageId` of the own prompt, and the echo
/// comes after the response, but the two can arrive here in either order.
/// Thus the loop keeps the ids of the echoes and the idles that follow
/// them, and it decides when it has both facts.
///
/// A completing newline follows the answer when the last chunk does not
/// end with one, so a shell prompt does not glue onto the answer.
///
/// - Parameter inputs: The session's updates, subscribed before the
///   prompt, and the `messageId` of the own prompt.
/// - Returns: The stop reason, or `nil` when the stream ended with no
///   idle update after the own echo — the connection died before the
///   prompt ended.
func streamAnswer(from inputs: AsyncStream<AnswerInput>) async -> StopReason? {
  var wroteText = false
  var endedWithNewline = false
  var ownMessageId: MessageId?
  var echoes: [MessageId] = []
  var idlesAfterEcho: [MessageId: StopReason?] = [:]
  for await input in inputs {
    switch input {
    case .ownMessage(let messageId):
      ownMessageId = messageId
    case .update(.agentMessageChunk(let chunk)):
      guard case .text(let content) = chunk.content else { break }
      FileHandle.standardOutput.write(Data(content.text.utf8))
      wroteText = true
      endedWithNewline = content.text.hasSuffix("\n")
    case .update(.userMessage(let echo)):
      echoes.append(echo.messageId)
    case .update(.stateUpdate(.idle(let idle))):
      for messageId in echoes where idlesAfterEcho[messageId] == nil {
        idlesAfterEcho[messageId] = .some(idle.stopReason)
      }
    case .update:
      break
    }
    if let ownMessageId, let stopReason = idlesAfterEcho[ownMessageId] {
      if wroteText && !endedWithNewline {
        FileHandle.standardOutput.write(Data("\n".utf8))
      }
      return stopReason
    }
  }
  return nil
}

// MARK: - The one-shot turn

/// Spawns the agent, drives one prompt turn over ACP, and returns the
/// process exit code.
///
/// The flow is the client plan's own: initialize → session/new(cwd) →
/// session/prompt → stream the answer → exit at the stop reason. The
/// `AgentProcess` owns the spawned agent — its process group is killed
/// and reaped on `shutdown()` and on transport teardown — so no agent
/// process remains after this function returns.
///
/// - Parameters:
///   - prompt: The one prompt to send.
///   - agentCommand: The absolute path of the agent executable.
/// - Returns: `EXIT_SUCCESS` for `end_turn`; `EXIT_FAILURE` for a
///   refusal, a cancellation, or an error.
@MainActor
func runOneShotTurn(prompt: String, agentCommand: String) async -> Int32 {
  do {
    let agent = try AgentProcess(command: agentCommand, arguments: ["acp"])
    defer { agent.shutdown() }
    let model = ConnectionModel()
    // No time limit: a prompt waits for the model, and a request of the agent
    // can wait for a person. A cancel and the close of the connection end it.
    let connection = await model.connect(
      over: agent.transport, logger: .standardError, requestTimeLimit: .noLimit)

    _ = try await connection.initialize(
      InitializeRequest(
        info: Implementation(name: clientName, version: clientVersion),
        protocolVersion: ACPClient.supportedProtocolVersion,
        capabilities: clientCapabilities))

    // The process working directory is always absolute, and the wire
    // type carries the string as sent, so there is nothing to refuse
    // here. The agent judges the path: `cwd` must be absolute, and it
    // is part of the root set of the session.
    let cwd = AbsolutePath(rawValue: FileManager.default.currentDirectoryPath)
    let session = try await connection.newSession(NewSessionRequest(cwd: cwd))

    // Subscribe before the prompt, so the stream holds each update of
    // the prompt in order.
    let updates = connection.subscribe(to: session.sessionId).updates
    let (inputs, input) = AsyncStream.makeStream(of: AnswerInput.self)
    let forwarder = Task {
      for await case .update(let update) in updates {
        input.yield(.update(update))
      }
      input.finish()
    }
    defer { forwarder.cancel() }
    let answer = Task { await streamAnswer(from: inputs) }
    do {
      let response = try await connection.prompt(
        PromptRequest(prompt: [.text(TextContent(text: prompt))], sessionId: session.sessionId)
      )
      input.yield(.ownMessage(response.messageId))
    } catch {
      answer.cancel()
      _ = await answer.value
      await connection.close()
      logToStandardError("the prompt turn failed: \(error)")
      return EXIT_FAILURE
    }

    let stopReason = await answer.value
    await connection.close()
    guard let stopReason else {
      logToStandardError("the connection ended before the prompt reached an idle state")
      return EXIT_FAILURE
    }
    logToStandardError("stop reason: \(stopReason.wireValue)")
    return stopReason == .endTurn ? EXIT_SUCCESS : EXIT_FAILURE
  } catch {
    logToStandardError("acp-print failed: \(error)")
    return EXIT_FAILURE
  }
}

// MARK: - 1. The one positional prompt argument

let arguments = CommandLine.arguments
let namesAgent =
  arguments.count == argumentCountWithNamedAgent && arguments[agentFlagIndex] == agentFlag
guard arguments.count == argumentCountWithDefaultAgent || namesAgent else {
  logToStandardError("usage: acp-print [\(agentFlag) <agent executable>] <prompt>")
  exit(EXIT_FAILURE)
}
let agentExecutableName = namesAgent ? arguments[agentNameIndex] : defaultAgentExecutableName
let promptText = arguments[arguments.count - promptIndexFromEnd]

// MARK: - 2. The sibling agent binary

// `AgentProcess` requires an absolute path, and the build puts both
// example executables into one products directory, so the agent stands
// beside this binary.
guard let ownExecutable = Bundle.main.executableURL else {
  logToStandardError("acp-print cannot resolve its own executable path")
  exit(EXIT_FAILURE)
}
let agentCommand =
  ownExecutable
  .deletingLastPathComponent()
  .appendingPathComponent(agentExecutableName)
  .path
guard FileManager.default.isExecutableFile(atPath: agentCommand) else {
  logToStandardError(
    "acp-print needs \(agentExecutableName) beside its own binary; none stands at \(agentCommand)")
  exit(EXIT_FAILURE)
}

// MARK: - 3. Run the turn and exit at the stop reason

exit(await runOneShotTurn(prompt: promptText, agentCommand: agentCommand))

import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// A prompt whose mail is not in its session yet when a stop comes from outside its own session:
/// the cancel of a parent session, and the orderly shutdown of the process.
///
/// A person can type in the tab of a sub-agent session. Each test puts the stop at the one point
/// where the prompt passed its wait for the MCP servers and did not send its mail: the wait of
/// the prompt is the seam, and it returns only when the whole stop ended.
@Suite(.closesHarnesses) struct PromptCancelTreeTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "PromptCancelTreeTests"

  /// The name of the agent of the child run.
  private static let childAgent = "cancel-child"

  /// The prompt of the root that starts the child run.
  private static let rootPrompt = "CANCEL-ROOT-STARTS-A-CHILD"

  /// The prompt of the child run.
  private static let childPrompt = "CANCEL-CHILD-RUNS"

  /// The prompt that a person sends to a session, and that the model holds until a cancel.
  private static let heldPrompt = "CANCEL-HELD-PROMPT"

  /// The first text of the child run, which the model holds after.
  private static let childText = "the child works"

  /// The script: the model holds ``heldPrompt``, holds the run of the child after its first text,
  /// and starts the child for the root.
  private static let script: [ScriptedPassStep] = [
    .onPrompt(containing: heldPrompt, play: [.hold]),
    .onPrompt(containing: childPrompt, play: [.textDelta(childText), .hold]),
    .onPrompt(
      containing: rootPrompt,
      play: [AgentsToolTests.startAgentCall(agent: childAgent, prompt: childPrompt), .endPass]),
    .endPass,
  ]

  /// A `session/cancel` of a parent marks a prompt that a person sent to its child session,
  /// before the cancel returns, so a prompt whose mail is not in the child yet sends none. The
  /// run of the child works when the person sends the prompt, so the child takes mail.
  ///
  /// The cancel also ends the run of the child, and the end of that run closes the child session
  /// a moment later. A prompt that only that close marked could send its mail before, and the
  /// closing session refused it: the person got an error for a prompt that a stop ended. The
  /// test reads the mark when the cancel returns, so it does not depend on the time of the close.
  @Test func aCancelOfAParentStopsAPromptOfItsChildBeforeItsMail() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-repo")
    try AgentsToolTests.writeAgent(named: Self.childAgent, in: cwd)
    let fixture = try await ScriptedPromptFixture.make(
      script: Self.script, label: Self.label, workingDirectory: cwd)
    let (agent, root) = (fixture.harness.agent, fixture.sessionId)
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: root, text: Self.rootPrompt))
    let updates = try await fixture.collector.wait(for: "the first text of the child") { updates in
      ScriptedPromptFixture.agentText(in: updates.filter { $0.sessionId != root })
        .contains(Self.childText)
    }
    let childId = try #require(updates.first { $0.sessionId != root }?.sessionId)
    let child = try #require(await agent.sessions[childId])
    let owner = PromptStateOwner(ledger: child.stateLedger)
    await agent.addOpenPrompt(owner, to: childId)
    let ends = WatchedValue<[StopReason]>([])
    let isMarkedAtTheCancel = WatchedValue<Bool?>(nil)
    let prompt = PromptExecution(
      promptBlocks: [], promptState: owner, modelName: syntheticModelName,
      modelPrompt: Self.heldPrompt,
      // The person stops the parent here. The task of its own lets the whole stop end, also
      // when the stop marks this prompt and so ends this wait.
      mcpServersSettled: {
        await Task {
          await agent.sessionCancel(CancelSessionNotification(sessionId: root))
          let isMarked = await owner.cancelRequested
          isMarkedAtTheCancel.update { $0 = isMarked }
          _ = try? await fixture.collector.wait(for: "the idle of the root after its cancel") {
            ScriptedPromptFixture.idleCount(in: $0.filter { $0.sessionId == root }) > 0
          }
        }.value
      })

    await prompt.run(session: child.session, projector: child.projector) { reason in
      ends.update { $0.append(reason) }
    }
    let transcript = await child.session.transcript
    await fixture.close()

    #expect(isMarkedAtTheCancel.value == true)
    // The child had its first prompt, of its run. The prompt of the person sent no mail.
    #expect(transcript.count { if case .prompt = $0 { true } else { false } } <= 1)
    // The end event comes only while the child session lives; it never tells an error.
    #expect(ends.value.allSatisfy { $0 == .cancelled }, "\(ends.value)")
  }

  /// The orderly shutdown in the same place cancels no prompt: it marks the prompt as
  /// interrupted, and closes the session. The closed session then refuses the mail, so no prompt
  /// goes into its transcript, and the stopped projector gives the prompt no end. This pins the
  /// behaviour.
  @Test func aShutdownBeforeTheMailOfAPromptRefusesTheMail() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta("never"), .endPass], label: "\(Self.label)-shutdown")
    let (agent, sessionId) = (fixture.harness.agent, fixture.sessionId)
    let entry = try #require(await agent.sessions[sessionId])
    let owner = PromptStateOwner(ledger: entry.stateLedger)
    await agent.addOpenPrompt(owner, to: sessionId)
    let ends = WatchedValue<[StopReason]>([])
    let prompt = PromptExecution(
      promptBlocks: [], promptState: owner, modelName: syntheticModelName,
      modelPrompt: "sent after the shutdown",
      mcpServersSettled: { await Task { await agent.shutdown() }.value })

    await prompt.run(session: entry.session, projector: entry.projector) { reason in
      ends.update { $0.append(reason) }
    }
    let transcript = await entry.session.transcript

    #expect(await owner.interruptRequested)
    #expect(await !owner.cancelRequested)
    #expect(!transcript.contains { if case .prompt = $0 { true } else { false } })
    #expect(ends.value.isEmpty)
  }
}

extension RoutedACPAgent {
  /// Adds the owner of a prompt to the open prompts of a session, as `session/prompt` does when
  /// it accepts a prompt.
  ///
  /// - Parameters:
  ///   - owner: The owner of the prompt.
  ///   - sessionId: The session.
  func addOpenPrompt(_ owner: PromptStateOwner, to sessionId: SessionId) {
    sessions[sessionId]?.openPrompts.append(owner)
  }
}

import Foundation
import FoundationModelsACP
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsRouter

/// The agent part of one session composition: the agent, the rendered text
/// of its instructions, and the role of the `AGENT.md` of the working
/// directory.
struct SessionAgentPrompt {
  /// The agent of the session.
  let agent: ComposedSessionAgent

  /// The rendered instructions of the agent (its body, then the bodies of
  /// its `skills:` preload), or `nil` for the builtin floor.
  let text: String?

  /// The definition of the agent, or `nil` for the builtin floor. Its
  /// `tools:` and `disallowedTools:` keys filter the surface of the session
  /// (``SessionSurface/applying(agent:)``).
  let definition: AgentDefinition?

  /// The role of the `AGENT.md` of the working directory in the
  /// instructions of the session.
  let workingDirectoryAgent: InstructionsAssembler.WorkingDirectoryAgent
}

extension RoutedACPAgent {
  /// Resolves the agent of one session (ACPA-1, ``SessionAgentResolution``).
  ///
  /// A new session resolves its agent from the `agent` option, the
  /// `AGENT.md` of the working directory, and the default agent. A resumed
  /// session reads the agent that ``SessionAgentStore`` recorded; a session
  /// with no record resolves as a new session with no option.
  ///
  /// The session resolves its agent one time, before it makes its skills
  /// registry: the template values of the skills follow the `tools:` and
  /// `disallowedTools:` keys of the agent
  /// (``ToolCatalog/skillsTemplateContext(_:mode:sessionAgent:)``).
  ///
  /// - Parameters:
  ///   - catalog: The agent catalog of the session.
  ///   - requested: The value of the `agent` option, or `nil` for none.
  ///   - resumedSessionId: The id of the resumed session, or `nil` for a new
  ///     session.
  ///   - workingDirectory: The working directory of the session.
  ///   - transcriptRoot: The recording root of the session.
  /// - Returns: The resolved agent.
  /// - Throws: `RequestError.invalidConfigOptionValue(id:)` for an unknown
  ///   agent. `RequestError.unreadableSessionAgent(file:in:reason:)` when the
  ///   `AGENT.md` of the working directory cannot be read.
  ///   `CancellationError` at once when the task is cancelled during that
  ///   read (card ^bzk6xe7).
  func resolveSessionAgent(
    in catalog: AgentCatalog,
    requested: String?,
    resuming resumedSessionId: SessionId?,
    workingDirectory: URL,
    transcriptRoot: URL
  ) async throws -> ResolvedSessionAgent {
    let layerRoots = settingsFolders.stack(for: .agents, workingDirectory: workingDirectory)
      .layers.map(\.root)
    let recorded = resumedSessionId.flatMap { id in
      SessionAgentStore.choice(of: id, in: transcriptRoot)
    }
    guard let recorded else {
      return try await SessionAgentResolution.resolve(
        requested: requested, catalog: catalog, workingDirectory: workingDirectory,
        layerRoots: layerRoots)
    }
    return try await SessionAgentResolution.restore(
      recorded, catalog: catalog, workingDirectory: workingDirectory, layerRoots: layerRoots)
  }

  /// Renders the instructions of the resolved agent of one session.
  ///
  /// The body of the agent renders with `templateContext`, the values of
  /// the tool groups of the session with the `tools:` and
  /// `disallowedTools:` keys of the agent applied
  /// (``ToolCatalog/skillsTemplateContext(_:mode:sessionAgent:)``). Thus the
  /// body and the skills of the session read the same values.
  ///
  /// - Parameters:
  ///   - resolved: The agent that ``resolveSessionAgent(in:requested:resuming:workingDirectory:transcriptRoot:)``
  ///     gave.
  ///   - catalog: The agent catalog that `resolved` came from.
  ///   - runner: The agent runner of the session surface, over the same
  ///     catalog. A surface that the catalog composes always has one.
  ///   - templateContext: The template values of the body.
  /// - Returns: The agent and its instructions.
  /// - Throws: The render failure of the agent.
  func composeSessionAgent(
    _ resolved: ResolvedSessionAgent, catalog: AgentCatalog, runner: AgentRunner?,
    templateContext: [String: TemplateValue]
  ) async throws -> SessionAgentPrompt {
    SessionAgentPrompt(
      agent: ComposedSessionAgent(
        choice: resolved.choice,
        option: ConfigOptions.AgentOption(catalog: catalog, agent: resolved),
        slot: startSlot(of: resolved.definition),
        name: name(of: resolved)),
      text: try await renderedInstructions(
        of: resolved.definition, runner: runner, templateContext: templateContext),
      definition: resolved.definition,
      workingDirectoryAgent: resolved.workingDirectoryAgent)
  }

  /// The name of the agent of a session (D199 (b)): the `name` key of its
  /// `AGENT.md`. The default agent with no `name` key, and the builtin
  /// floor, have the name that the host gave (``agentName``).
  ///
  /// - Parameter resolved: The resolved agent of the session.
  /// - Returns: The name, or `nil` when the agent has no name.
  private func name(of resolved: ResolvedSessionAgent) -> String? {
    guard let name = resolved.definition?.name else {
      return resolved.choice.id == AgentCatalog.defaultAgentID ? agentName : nil
    }
    return name
  }

  /// The start slot of a session for the `model:` key of its agent
  /// (``ConfigOptions/slot(forAgentModel:)``). A value that names no slot
  /// gives a warning in the log.
  ///
  /// - Parameter definition: The agent, or `nil` for the builtin floor.
  /// - Returns: The slot.
  private func startSlot(of definition: AgentDefinition?) -> ModelSlot {
    let start = ConfigOptions.slot(forAgentModel: definition?.model)
    if let warning = start.warning {
      ACPAgentTelemetry.logger(.session).warning("\(warning)")
    }
    return start.slot
  }

  /// The rendered instructions of the session agent. Each skill of its
  /// `skills:` preload that cannot load gives a warning in the log.
  ///
  /// - Parameters:
  ///   - definition: The agent, or `nil` for the builtin floor.
  ///   - runner: The agent runner that renders the agent, or `nil` for a
  ///     surface with no agents mount. The catalog always composes the
  ///     mount, thus `nil` is a defect: the session then gets the builtin
  ///     floor and the log tells it.
  ///   - templateContext: The template values of the body.
  /// - Returns: The text, or `nil` for the builtin floor.
  /// - Throws: The render failure of the agent.
  private func renderedInstructions(
    of definition: AgentDefinition?, runner: AgentRunner?,
    templateContext: [String: TemplateValue]
  ) async throws -> String? {
    guard let definition else {
      return nil
    }
    guard let runner else {
      assertionFailure("The session surface has no agents mount.")
      ACPAgentTelemetry.logger(.session).error(
        "The session surface has no agent runner. The session gets the builtin instructions.")
      return nil
    }
    let instructions = try await runner.sessionAgentInstructions(
      for: definition, templateContext: templateContext)
    for diagnostic in instructions.diagnostics {
      ACPAgentTelemetry.logger(.session).warning(
        "The session agent has a skill that it cannot preload: \(diagnostic)")
    }
    return instructions.text
  }

  /// Records the agent of a new session with its recording, so a resume
  /// composes the same agent. A failure is logged and does not fail the
  /// session.
  ///
  /// - Parameters:
  ///   - composition: The composition of the new session.
  ///   - sessionId: The id of the new session.
  func recordSessionAgent(of composition: SessionComposition, for sessionId: SessionId) {
    guard let choice = composition.agent?.choice else {
      return
    }
    recordAgent(choice, for: sessionId, in: composition.transcriptRoot)
  }

  /// Records `choice` as the agent of a session (``SessionAgentStore``). A failed write goes to
  /// the log and does not fail the session: the next composition of the session then resolves
  /// its agent again.
  ///
  /// - Parameters:
  ///   - choice: The agent of the session.
  ///   - sessionId: The id of the session.
  ///   - transcriptRoot: The recording root of the session.
  func recordAgent(_ choice: SessionAgentChoice, for sessionId: SessionId, in transcriptRoot: URL) {
    do {
      try SessionAgentStore.record(choice, for: sessionId, in: transcriptRoot)
    } catch {
      ACPAgentTelemetry.logger(.session).warning(
        "The agent of the session was not recorded. The next composition of the session resolves the agent again.",
        metadata: ACPAgentTelemetry.errorMetadata(error, sessionId: sessionId))
    }
  }
}

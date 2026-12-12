import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The `settings` group in a session (ACPA-17, D100 (f), card ^hz0xypm): the session mounts its
/// `SettingsTool` under the noun `settings` as a group only, with no verb, thus the model reaches
/// the settings with `tools.graphql` and the group `settings`, as it reaches each other group.
///
/// The proof reads the file system: the `config.yaml` of the session level
/// of the cwd holds the value that the mutation wrote.
@Suite(.closesHarnesses) struct SettingsToolSessionTests {
  /// The prompt text that starts the scripted `runCode` call.
  private static let promptText = "Change one setting of this folder"

  /// The value of `compaction.trigger` that the mutation writes.
  private static let sessionTrigger = 0.9

  /// The label of the outcome line of the mutation.
  private static let setLabel = "set"

  /// The label of the outcome line of the query.
  private static let readLabel = "read"

  /// The `SettingLevel` and `SettingLayer` name of the session level.
  private static let sessionLevel = SettingsGraphFixture.sessionLevel

  /// The snippet for the session folder `cwd`: an `update` mutation on the session level and a
  /// `show` query of the group `settings`. In a snippet, `tools.graphql` gives the data of the
  /// response. Each call reports the level and the value of its response on one labeled line.
  private static func settingsCode(cwd: String) -> String {
    """
    let set;
    let read;
    try {
      set = await tools.graphql(
        'mutation { settings { update(input: {id: "compaction.trigger", value: \(sessionTrigger), level: \(sessionLevel), cwd: "\(cwd)"}) { level } } }');
      read = await tools.graphql(
        '{ settings { show(id: "compaction.trigger", cwd: "\(cwd)") { value level } } }');
    } catch (error) { return String(error && error.message ? error.message : error); }
    return ["\(setLabel)=" + set.settings.update.level,
            "\(readLabel)=" + read.settings.show.level + " " + read.settings.show.value].join("\\n");
    """
  }

  /// A `runCode` call of the session sets a value on the session level
  /// and reads it back with the group `settings` of `tools.graphql`: the `config.yaml` of the
  /// session level of the cwd holds the value, and the query gives the
  /// value and the session level.
  @Test func aRunCodeCallChangesTheSessionLevelOfTheCwd() async throws {
    let cwd = makeResolvedDirectory(label: "SettingsToolSessionTests-run-code-cwd")
    let fixture = try await ScriptedPromptFixture.make(
      script: try ScriptedPromptFixture.makeToolPromptScript(code: Self.settingsCode(cwd: cwd.path)),
      label: "SettingsToolSessionTests-run-code", workingDirectory: cwd)

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.promptText)
    await fixture.close()

    let answer = SkillsLibraryTests.toolCallText(in: run.updates)
    #expect(answer.contains("\(Self.setLabel)=\(Self.sessionLevel)"), "\(answer)")
    #expect(
      answer.contains("\(Self.readLabel)=\(Self.sessionLevel) \(Self.sessionTrigger)"), "\(answer)")
    let sessionFolder = fixture.cwd.appendingPathComponent(
      ".\(AgentClientHarness.dotfolderName)", isDirectory: true)
    let configText = try textOnDisk(at: ConfigCommandFixture.configURL(in: sessionFolder))
    #expect(configText.contains("trigger: \(Self.sessionTrigger)"), "\(configText)")
  }
}

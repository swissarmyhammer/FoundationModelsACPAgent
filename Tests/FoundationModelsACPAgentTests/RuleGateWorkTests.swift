import Foundation
import FoundationModels
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The rule work of each call that the rule gate of a session checks
/// (``RuleGateWork``): a call inside a `runCode` snippet that the check of
/// Multitool gives, and a snippet.
@Suite struct RuleGateWorkTests {
  /// The command of the shell calls of the tests.
  private static let pushCommand = "git push origin main"

  /// The arguments of a shell call with ``pushCommand``.
  private static let pushArgumentsJSON = #"{"command":"git push origin main"}"#

  /// The op of a shell call, as Multitool gives it.
  private static let shellOp = "run shell"

  /// The code of a snippet that calls the shell.
  private static let shellSnippet = "return await tools.shell.run({ command: text });"

  /// The arguments of a delete of a file inside a snippet.
  private static let deleteArgumentsJSON = #"{"path":"/tmp/a"}"#

  /// A shell call inside a snippet is a shell command with the command that
  /// the call runs.
  @Test
  func aShellCallInsideASnippetIsTheShellCommandOfTheCall() {
    let call = InnerCall(
      path: RuleGateWork.shellRunPath, op: Self.shellOp, argumentsJSON: Self.pushArgumentsJSON,
      facts: OperationFact.allCases)

    #expect(RuleGateWork.work(of: call) == .shell(command: Self.pushCommand))
  }

  /// A shell call whose command is not text gives its whole arguments as the
  /// command, so that no hint can drop the rule.
  @Test
  func aShellCallWithNoCommandTextGivesItsArgumentsAsTheCommand() {
    let arguments = #"{"command":["git","push"]}"#
    let call = InnerCall(
      path: RuleGateWork.shellRunPath, op: Self.shellOp, argumentsJSON: arguments,
      facts: OperationFact.allCases)

    #expect(RuleGateWork.work(of: call) == .shell(command: arguments))
  }

  /// A nested `runCode` is a snippet with its code and no call.
  @Test
  func aNestedRunCodeIsASnippetWithItsCode() throws {
    let arguments = String(decoding: try JSONEncoder().encode(Self.shellSnippet), as: UTF8.self)
    let call = InnerCall(
      path: RuleGateWork.runCodePath, op: RuleGateWork.runCodePath, argumentsJSON: arguments,
      facts: [.change])

    #expect(
      RuleGateWork.work(of: call)
        == .snippet(code: Self.shellSnippet, calls: []))
  }

  /// Each other call inside a snippet is a tool call with the raw `op` of
  /// its binding, its arguments and the facts that Multitool gives. The
  /// gate resolves the `op` with the lookup of the session.
  @Test
  func anotherCallInsideASnippetIsAToolCallWithItsFacts() {
    let call = InnerCall(
      path: "files.delete", op: "delete files", argumentsJSON: Self.deleteArgumentsJSON,
      facts: [.change, .delete])

    #expect(
      RuleGateWork.work(of: call)
        == .toolCall(
          tool: "files", op: "delete files", argumentsJSON: Self.deleteArgumentsJSON,
          isReadOnly: false, facts: [.change, .delete]))
  }

  /// A call inside a snippet whose operation Multitool resolved is a tool call with the
  /// declared name of that operation, not the op of its binding: `tools.files.edit` runs
  /// `edit file`, so a `commands: [files edit file]` rule sees the exact operation.
  @Test
  func aCallInsideASnippetHasTheDeclaredNameOfItsOperation() {
    let operation = OperationDescriptor(
      verb: "edit", noun: "file", opString: "edit file", description: "Edits a file.",
      parameters: [], facts: [.change])
    let call = InnerCall(
      path: "files.edit", op: "edit files", argumentsJSON: Self.deleteArgumentsJSON,
      facts: [.change], operation: operation)

    #expect(
      RuleGateWork.work(of: call)
        == .toolCall(
          tool: "files", op: "edit file", argumentsJSON: Self.deleteArgumentsJSON,
          isReadOnly: false, facts: [.change]))
  }

  // MARK: - An unresolved operation

  /// A call inside a snippet that Multitool cannot resolve (it has each fact of Multitool, for
  /// example a tool of an MCP server) has each fact of Rules, `first-read` too, so each rule
  /// about each action sees it.
  @Test
  func anUnresolvedCallInsideASnippetHasEachFactOfRules() {
    let call = InnerCall(
      path: "remote.post", op: "post", argumentsJSON: Self.deleteArgumentsJSON,
      facts: OperationFact.allCases)

    #expect(
      RuleGateWork.work(of: call)
        == .toolCall(
          tool: "remote", op: "post", argumentsJSON: Self.deleteArgumentsJSON, isReadOnly: false,
          facts: RuleWork.unknownFacts))
  }

  /// A tool call of the model that resolves no declared operation has each fact of Rules, so a
  /// rule about a read or about a delete sees it as a rule about a change does.
  @Test
  func aToolCallThatResolvesNoOperationHasEachFactOfRules() {
    let work = RuleGateWork.work(
      ofToolCall: "unknown", argumentsJSON: Self.deleteArgumentsJSON, among: [],
      lookup: RuleGateWork.operationLookup(of: []))

    #expect(
      work
        == .toolCall(
          tool: "unknown", op: nil, argumentsJSON: Self.deleteArgumentsJSON, isReadOnly: false,
          facts: RuleWork.unknownFacts))
  }

  // MARK: - The graphql tool

  /// The tools of a session with the model tool `graphql`: the session tools
  /// of a registry with no entry.
  ///
  /// - Returns: The tools.
  /// - Throws: The error of the mount.
  private static func graphQLTools() throws -> [any FoundationModels.Tool] {
    try MultiTool.Registry(surface: APISurface(entries: []), tools: [:]).makeSessionTools(
      selection: nil)
  }

  /// The work of a model call of `graphql` with `query`.
  ///
  /// - Parameter query: The document.
  /// - Returns: The work.
  /// - Throws: The error of the mount or of the encode.
  private static func graphQLWork(_ query: String) throws -> RuleWork {
    let tools = try graphQLTools()
    let arguments = String(
      decoding: try JSONSerialization.data(withJSONObject: ["query": query]), as: UTF8.self)
    return RuleGateWork.work(
      ofToolCall: ToolCatalog.graphQLToolName, argumentsJSON: arguments, among: tools,
      lookup: RuleGateWork.operationLookup(of: tools))
  }

  /// The read-only mark of a work.
  ///
  /// - Parameter work: The work.
  /// - Returns: The mark of a tool call, or `nil` for another work.
  private static func isReadOnly(_ work: RuleWork) -> Bool? {
    guard case .toolCall(_, _, _, let isReadOnly, _, _) = work else {
      return nil
    }
    return isReadOnly
  }

  /// A model call of `graphql` whose document has only queries reads only.
  @Test
  func aGraphQLQueryOfTheModelReadsOnly() throws {
    #expect(Self.isReadOnly(try Self.graphQLWork("{ remotes { session } }")) == true)
  }

  /// A model call of `graphql` with a mutation changes something.
  @Test
  func aGraphQLMutationOfTheModelChangesSomething() throws {
    let work = try Self.graphQLWork(#"mutation { remotes { forget(name: "a") { name } } }"#)

    #expect(Self.isReadOnly(work) == false)
  }

  /// A document with a query and a mutation changes something: the
  /// operation name can choose the mutation.
  @Test
  func aGraphQLDocumentWithAMutationBesideAQueryChangesSomething() throws {
    let work = try Self.graphQLWork(
      #"query A { remotes { session } } mutation B { remotes { forget(name: "a") { name } } }"#)

    #expect(Self.isReadOnly(work) == false)
  }

  /// A document that does not parse changes something: the gate cannot read
  /// it (fail closed).
  @Test
  func aGraphQLDocumentThatDoesNotParseChangesSomething() throws {
    #expect(Self.isReadOnly(try Self.graphQLWork("{ remotes {")) == false)
  }

  /// A `tools.graphql` call inside a snippet whose document has only
  /// queries reads only.
  @Test
  func aGraphQLQueryInsideASnippetReadsOnly() throws {
    let call = InnerCall(
      path: ToolCatalog.graphQLToolName, op: ToolCatalog.graphQLToolName,
      argumentsJSON: #"{"query":"{ remotes { session } }"}"#, facts: [.change])

    #expect(Self.isReadOnly(RuleGateWork.work(of: call)) == true)
  }

  /// A document with a subscription does not only read.
  @Test
  func aGraphQLSubscriptionOfTheModelDoesNotOnlyRead() throws {
    #expect(Self.isReadOnly(try Self.graphQLWork("subscription { remotes { changed } }")) == false)
  }

  /// A `tools.graphql` query inside a snippet keeps the facts that Multitool gives for the
  /// call.
  @Test
  func aGraphQLQueryInsideASnippetKeepsTheFactsOfTheCall() {
    let arguments = #"{"query":"{ remotes { session } }"}"#
    let call = InnerCall(
      path: ToolCatalog.graphQLToolName, op: ToolCatalog.graphQLToolName,
      argumentsJSON: arguments, facts: [.read, .network])

    #expect(
      RuleGateWork.work(of: call)
        == .toolCall(
          tool: ToolCatalog.graphQLToolName, op: nil, argumentsJSON: arguments, isReadOnly: true,
          facts: [.read, .network]))
  }

  /// A snippet that names a tool has no call: the inner call check sees
  /// each call with its real values.
  @Test
  func aSnippetThatNamesAToolHasNoCall() {
    #expect(
      RuleGateWork.snippet(code: Self.shellSnippet) == .snippet(code: Self.shellSnippet, calls: []))
  }
}

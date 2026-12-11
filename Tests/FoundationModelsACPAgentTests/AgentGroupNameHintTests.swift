import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The corrections of the old names in the groups `settings` and `profiles` of `sah` (card
/// ^c7q8e89 has the method; card ^4gj3a0j). A document is strict: each old name fails validation,
/// and the correction names the name of the schema.
///
/// The old names are those that the endpoints rewrote before GraphQL was strict, and the names of
/// the root fields of the endpoints, which a group gives other names. A name hint of a group is
/// only for an old name that the nearest-name search does not correct.
///
/// An old name of a feed that the search does not correct is a known issue: the builder of the
/// hints (`GraphQLNameHints(group:)` of Extras) has no position for a feed of a group.
@Suite struct AgentGroupNameHintTests {
  /// Each old name of a query and of a mutation of the two groups.
  @Test(arguments: GroupOldName.all)
  func anOldNameGetsTheCorrection(oldName: GroupOldName) async throws {
    let endpoint = try Self.endpoint()

    let reply = try GraphQLReply(
      try await endpoint.execute(
        query: oldName.document, variables: [:], operationName: nil, viewer: nil))

    oldName.expectCorrection(in: reply)
  }

  /// Each old name of the feed of the two groups and of its arguments.
  @Test(arguments: GroupOldName.subscriptions)
  func anOldSubscriptionNameGetsTheCorrection(oldName: GroupOldName) async throws {
    let endpoint = try Self.endpoint()
    var events = try await endpoint.subscribe(
      query: oldName.document, variables: [:], operationName: nil, viewer: nil
    ).makeAsyncIterator()

    let reply = try GraphQLReply(try #require(try await events.next()))

    oldName.expectCorrection(in: reply)
  }

  /// Each old name of a feed that only a hint can correct. It fails validation, and its
  /// correction does not name the name of the schema until Extras can give a feed a hint.
  @Test(arguments: GroupOldName.subscriptionsThatNeedAHint)
  func anOldSubscriptionNameThatNeedsAHintFailsValidation(oldName: GroupOldName) async throws {
    let endpoint = try Self.endpoint()
    var events = try await endpoint.subscribe(
      query: oldName.document, variables: [:], operationName: nil, viewer: nil
    ).makeAsyncIterator()

    let reply = try GraphQLReply(try #require(try await events.next()))

    #expect(Set(reply.codes) == [GraphQLReply.validationFailedCode], "\(reply.text)")
    withKnownIssue("Extras: GraphQLNameHints(group:) has no position for a feed of a group") {
      #expect(reply.corrections.contains { $0.contains("\"\(oldName.to)\"") }, "\(reply.text)")
    }
  }

  /// The name hints of the two groups build: each hint agrees with its group.
  @Test func theNameHintsBuild() throws {
    #expect(try !SettingsGraph.oldGroupNameHints().isEmpty)
    #expect(try !ModelsGraph.oldGroupNameHints().isEmpty)
  }

  /// The endpoint `sah` over the schema-only groups of the two groups. A document that does not
  /// validate runs no group, so it needs no store.
  ///
  /// - Returns: The endpoint.
  /// - Throws: An error of the schema build.
  private static func endpoint() throws -> ComposedGraphQLEndpoint {
    try ComposedGraphQLEndpoint(
      groups: [try SettingsGraph.schemaOnlyGroup(), try ModelsGraph.schemaOnlyGroup()],
      gate: ComposedGraphQLGate(checks: [], isChildRun: false, sessionGroups: nil, folderCheck: nil)
    )
  }
}

/// One old name, the name of the schema, and a document with the old name.
struct GroupOldName: Sendable, CustomTestStringConvertible {
  /// The old name.
  let from: String

  /// The name of the schema.
  let to: String

  /// The document that uses the old name.
  let document: String

  /// The old name and its document, for the report of the test.
  var testDescription: String { "\(from): \(document)" }

  /// Checks that a reply refuses the old name with a correction that names the name of the
  /// schema.
  ///
  /// - Parameter reply: The reply of ``document``.
  func expectCorrection(in reply: GraphQLReply) {
    #expect(Set(reply.codes) == [GraphQLReply.validationFailedCode], "\(reply.text)")
    #expect(reply.corrections.contains { $0.contains("\"\(to)\"") }, "\(reply.text)")
  }

  /// Each old name of a query and of a mutation.
  static let all = settingsFields + settingsArguments + profilesFields + profilesArguments

  // MARK: - The group settings

  /// An `update` of the group `settings`, under the name `field`, with some `input` fields.
  private static func settingsMutation(_ field: String, input: String) -> String {
    "mutation { settings { \(field)(input: {\(input)}) { level } } }"
  }

  /// The `input` fields of an `update`.
  private static let updateInput = #"id: "compaction.trigger", value: 0.5, level: USER"#

  /// The `input` fields of a `clear`.
  private static let clearInput = #"id: "compaction.trigger", level: USER"#

  /// The old names of the fields of the group `settings`.
  private static let settingsFields: [GroupOldName] =
    ["set", "setSetting", "updateSetting"].map { name in
      GroupOldName(from: name, to: "update", document: settingsMutation(name, input: updateInput))
    }
    + ["unset", "remove", "removeSetting", "clearSetting"].map { name in
      GroupOldName(from: name, to: "clear", document: settingsMutation(name, input: clearInput))
    }
    + [
      GroupOldName(
        from: "setting", to: "show",
        document: #"{ settings { setting(id: "compaction.trigger") { level } } }"#),
      GroupOldName(
        from: "problems", to: "diagnostics",
        document: "{ settings { problems { __typename } } }"),
    ]

  /// The old names of the argument and of the `input` field `id`, and of `cwd`, at each position
  /// of the group `settings`.
  private static let settingsArguments: [GroupOldName] =
    ["key", "keys", "keyPath"].flatMap { name in
      [
        #"{ settings { show(\#(name): "compaction.trigger") { level } } }"#,
        settingsMutation(
          "update", input: #"\#(name): "compaction.trigger", value: 0.5, level: USER"#),
        settingsMutation("clear", input: #"\#(name): "compaction.trigger", level: USER"#),
      ].map { document in GroupOldName(from: name, to: "id", document: document) }
    }
    + workingDirectoryNames.flatMap { name in
      [
        #"{ settings { show(id: "compaction.trigger", \#(name): "/tmp") { level } } }"#,
        #"{ settings { diagnostics(\#(name): "/tmp") { __typename } } }"#,
        #"{ settings { cursor(\#(name): "/tmp") } }"#,
        settingsMutation("update", input: #"\#(updateInput), \#(name): "/tmp""#),
        settingsMutation("clear", input: #"\#(clearInput), \#(name): "/tmp""#),
      ].map { document in GroupOldName(from: name, to: "cwd", document: document) }
    }

  /// The old names of the working directory.
  private static let workingDirectoryNames = ["workingDirectory", "directory", "folder"]

  // MARK: - The group profiles

  /// A query of the group `profiles` under the name `field`.
  private static func profilesQuery(_ field: String, _ selection: String) -> String {
    "{ profiles { \(field) \(selection) } }"
  }

  /// A mutation of the group `profiles` under the name `field`, with some `input` fields.
  private static func profilesMutation(_ field: String, input: String) -> String {
    "mutation { profiles { \(field)(input: {\(input)}) { id } } }"
  }

  /// The `input` fields of an `add`.
  private static let addInput = #"id: "new", standard: ["a/b"]"#

  /// The `input` fields of an `update` and of a `remove`.
  private static let namedInput = #"id: "custom""#

  /// The old names of the fields of the group `profiles`.
  private static let profilesFields: [GroupOldName] =
    [
      GroupOldName(from: "slots", to: "models", document: profilesQuery("slots", "{ slot }")),
      GroupOldName(
        from: "listDiagnostics", to: "diagnostics",
        document: profilesQuery("listDiagnostics", "{ items { code } }")),
    ]
    + ["profiles", "modelProfiles", "presets", "listProfiles", "allProfiles"].map { name in
      GroupOldName(from: name, to: "list", document: profilesQuery(name, "{ items { name } }"))
    }
    + ["profile", "getProfile", "showProfile"].map { name in
      GroupOldName(
        from: name, to: "show", document: profilesQuery(#"\#(name)(id: "custom")"#, "{ name }"))
    }
    + ["addProfile", "createProfile"].map { name in
      GroupOldName(from: name, to: "add", document: profilesMutation(name, input: addInput))
    }
    + ["updateProfile", "editProfile"].map { name in
      GroupOldName(from: name, to: "update", document: profilesMutation(name, input: namedInput))
    }
    + ["removeProfile", "deleteProfile"].map { name in
      GroupOldName(from: name, to: "remove", document: profilesMutation(name, input: namedInput))
    }
    + [
      GroupOldName(
        from: "saveProfile", to: "save",
        document: profilesMutation("saveProfile", input: namedInput))
    ]

  /// The old names of the argument and of the `input` fields `id`, `content` and `layer` of the
  /// group `profiles`.
  private static let profilesArguments: [GroupOldName] =
    ["name", "profileName", "profileId", "profileID"].map { name in
      GroupOldName(
        from: name, to: "id", document: profilesQuery(#"show(\#(name): "custom")"#, "{ name }"))
    }
    + ["name", "profileName"].flatMap { name in
      [
        profilesMutation("add", input: #"\#(name): "new", standard: ["a/b"]"#),
        profilesMutation("update", input: #"\#(name): "custom""#),
        profilesMutation("remove", input: #"\#(name): "custom""#),
      ].map { document in GroupOldName(from: name, to: "id", document: document) }
    }
    + [("add", addInput), ("update", namedInput)].map { field, input in
      GroupOldName(
        from: "text", to: "content",
        document: profilesMutation(field, input: #"\#(input), text: "standard: [a/b]""#))
    }
    + ["source", "target"].flatMap { name in
      [("add", addInput), ("update", namedInput), ("remove", namedInput)].map { field, input in
        GroupOldName(
          from: name, to: "layer",
          document: profilesMutation(field, input: "\(input), \(name): USER"))
      }
    }

  // MARK: - The feeds

  /// Each old name of the feed of the two groups that the nearest-name search corrects.
  static let subscriptions: [GroupOldName] =
    [
      GroupOldName(
        from: "settingsChanges", to: "settingsChanged",
        document: "subscription { settingsChanges { cursor } }")
    ]
    + ["profileChanges", "profilesChanges"].map { name in
      GroupOldName(
        from: name, to: "profilesChanged", document: "subscription { \(name) { reason } }")
    }

  /// Each old name of a feed and of its arguments that only a hint can correct.
  static let subscriptionsThatNeedAHint: [GroupOldName] =
    [
      GroupOldName(
        from: "modelChanges", to: "profilesChanged",
        document: "subscription { modelChanges { reason } }"),
      GroupOldName(
        from: "since", to: "after",
        document: #"subscription { profilesChanged(since: "0") { reason } }"#),
    ]
    + workingDirectoryNames.map { name in
      GroupOldName(
        from: name, to: "cwd",
        document: #"subscription { settingsChanged(\#(name): "/tmp") { cursor } }"#)
    }
}

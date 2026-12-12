import FoundationModelsExtras

/// The name hints of the groups of the agent itself (`GraphQLNameHints(group:)` of Extras): the
/// real name of each old name that the nearest-name search does not correct. An old name still
/// fails validation; the correction names the field, the argument or the `input` field to use.
///
/// The builder checks each hint against the group. It has no position for a feed of a group, so
/// no old name of a feed or of its arguments has a hint.
enum AgentGroupNameHints {
  /// The table that `build` gives, or no hint when the build fails. A hint only adds text to a
  /// correction, so the group stays usable without it. `AgentGroupNameHintTests.theNameHintsBuild`
  /// proves that no build fails.
  ///
  /// - Parameters:
  ///   - group: The name of the group, for the log.
  ///   - build: Builds the table.
  /// - Returns: The table, or an empty table.
  static func orNone(group: String, _ build: () throws -> [String: String]) -> [String: String] {
    OwnSchemaBuilds.record(OwnSchemaBuilds.nameHints(ofGroup: group))
    do {
      return try build()
    } catch {
      assertionFailure("the name hints of the group \(group) did not build: \(error)")
      ACPAgentTelemetry.logger(.graphQLTunnel).error(
        "The name hints of the group \(group) did not build. A correction has no hint.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      return [:]
    }
  }
}

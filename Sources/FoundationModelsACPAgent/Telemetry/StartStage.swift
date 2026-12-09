/// One stage of the start of the agent: the work from the first call of the composition to the
/// agent that can serve `initialize`.
///
/// Each stage runs in one span ``ACPAgentTelemetry/SpanName/startStage``, with the raw value in
/// the attribute ``ACPAgentTelemetry/AttributeKey/startStage``. The `--telemetry-file` option of
/// the CLI writes each span with its time, so the file shows which stage holds a slow start
/// (card ^q28vtzz). The cases are in the order of the start.
enum StartStage: String, CaseIterable, Sendable {
  /// The router of the model source, and its recordings folder.
  case router

  /// The sync of the marketplaces at launch and the choice of the default profile.
  case profileChoice

  /// The load of the configuration of the working directory.
  case configuration

  /// The load of the rule book, and the start of the watches of its folders.
  case ruleBook

  /// The resolution of the resident profile through the router: the load of its models.
  case residentProfile

  /// The rule gate of the process.
  case ruleGate

  /// The load of the stored catalog of the transcript search index.
  case searchIndex

  /// The roots of the index of the external sessions. The index starts its build in its own
  /// tasks.
  case externalSessions

  /// The start of the schedules of the process.
  case schedules
}

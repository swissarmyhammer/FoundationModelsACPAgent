# Architecture

## No backward compatibility

This package has not shipped, and none of the swissarmyhammer packages has. We do not keep backward compatibility, and we do not write code for it.

- When a file format or an on-disk layout changes, write and read only the new one. Do not keep a reader for the old format, and do not write migration code. Data on disk in the old format may simply stop working.
- When an API changes, change every caller in the same change, or in the packages that depend on it. Do not keep deprecated aliases, shims, or old overloads.
- Do not keep a schema version only so that an old file can still be read.

This rule holds until we ship. When we ship, this section will say what we promise from then on.

## Sub-agent sessions

A sub-agent is an ACP child session. One code path serves all sessions: a child is an ordinary
session with a parent link and a set of permitted methods. No component is special for a child.
The README section "Sub-agent sessions" says what a client sees. This section says where the code
lives. All of it is in `Sources/FoundationModelsACPAgent/Agent/`.

- **The table and the tree.** `RoutedACPAgent` holds one table of sessions (`ActiveSession`).
  `SessionTree` holds the parent links, and refuses a second parent and a cycle.
  `SessionCapabilitySet` is the set of permitted methods of a session. A root permits every
  method. A child permits what its `subagent_update` advertises (`cancel` only).
  `requirePermitted(_:on:)` is the one check that the handlers use.
- **The announcement.** `SubagentAnnouncer` observes each agent run, and queues its
  `subagent_update` before any message that uses the id of the child. `SubagentAnnouncement`
  builds the update. `SessionAnnouncementGate` holds the events of a session until its
  announcement went out. The projector of the child session (`SessionProjector`) is the same type
  as the projector of a root. A new root session sends its name after the response of
  `session/new` or `session/fork`. The echo of each prompt waits for that name
  (`SessionNameAnnouncement`).
- **The link to the call.** `RunCallJoinTable` joins an `agents` call to the id of its run, so the
  final `tool_call_update` and the announcement name the same call. It also holds the holds on
  the final status of the `agents` calls (`AgentCallHolds`).
- **The messages.** `SubagentMessageProjector` makes the two `session_message` views of a message
  between a caller and a child. All sessions of one surface share it. The end of a child waits
  until the projector of its parent handled each message that the run posted
  (`SessionProjector.handleSentOutputs()`). So each view of the child comes before its final
  `idle`. A close, a shutdown or a cancel does not wait behind a compaction of the parent: it ends
  that wait. Only the close of a Router session cancels a compaction, so a `session/close` waits
  for the end of its open prompts after that close, not before. The projector of a parent never
  waits for the end of a child. It also reads the `messageDelivered` events of the session
  directory (`DirectoryMessageFeed`, `DirectoryMessageSource`), and gives the target of a
  directory message one incoming view with `SAH.SessionMessage` in `_meta` when the target takes
  the mail (ACPA-6).
- **The shutdown.** `SessionShutdownPause` pauses the open tool calls of a session and of the
  sessions nested in it. `SessionLifecycle` runs the order: suspend, pause, stop the runs, close.
  A user `session/close` cancels the runs, and a shutdown only stops them. The shutdown marks the
  agent (`isShuttingDown`) at its first step: `session/new`, `session/resume`, `session/fork` and
  `registerSession` then end with the coded error `AGENT_SHUT_DOWN` (`AgentShutdownRefusal`). A
  teardown of a session runs one time: a second caller, also the shutdown, waits for its end
  (`SessionTeardowns`). A closed root session leaves the session table at the end of its teardown,
  and `ClosedSessionStore` answers a request that names it from the session store. A cancel of
  `shutdownAfterConnectionTeardown()` marks the sessions as interrupted first, closes the open
  connections, and ends each wait for a stop (`CancellableWait`). The stop goes on with no waiter.
- **The end of the process.** The Kanban host (`HostKanban.shared`) and the folder watcher
  (`HostFolderWatcher.shared`) are of the process, so the shutdown of one agent does not close
  them. `HostProcessEnd.run(shuttingDown:)` (FoundationModelsACPAgentKanban) runs the order: the
  shutdown of each agent, then `KanbanHost.close()`, then `FolderWatcher.stop()`, last. A cancel
  cuts only the wait for the Kanban close: the agent shutdowns and the watcher stop run to their
  end. The exit paths of `acp-agent acp` and `acp-agent run` call it in `ProcessEndWindow`, where
  the first `SIGINT` or `SIGTERM` cancels it, and an app calls it at its quit.
- **The cold resume.** `SessionResume` is the entry. `SessionResumeNested` restores the
  interrupted children through the runner of FoundationModelsAgents. `SessionResumeOpenCalls`
  rebuilds the join of the open `agents` calls. `SessionResumeBackgroundCalls` ends or joins
  again each open call whose run was in the background, from the journal of the session.
  `SessionResumeReplay` replays the tree before the
  response. `SessionResumeChildSync` sends the current snapshots of the children after the
  response. `SessionResumeRedrive` starts the restored runs after the snapshots.
- **The hot resume.** `SessionResumeHot` lets a new connection take a live tree, with no
  teardown. `SessionResumeHold` keeps the live updates and the new questions of the tree from the
  take until after the response and the snapshots of the children, in one queue for the whole
  tree. `ElicitationRelay` reads the hold of its tree when a question starts.
- **The record of a call of a caller that is not live.** `AgentRunHost` gives the Agents runner
  the closure `callRecording` (`AgentEnvironment.withCallRecording`), as it gives `sessionEnding`.
  When a restored run ends and its caller session is not live, the runner records the completed
  `agents` call in the journal of the caller through
  `RouterSessionDirectory.recordCompletedCall`, before it mails the result. The next start reads the
  call as completed and does not run it again. When the record fails, the person gets a notice.
- **The tool output folder.** Each session has a local folder for the large outputs of its tools:
  `<local>/projects/<project key>/tool-output/<session ULID>/` (`AgentHome.toolOutputDirectory`).
  Each place that makes a `Router` gives it `AgentHome.toolOutputFolder`, and a child session gets
  the folder of its own id. The tools make the folder with mode `0700` and write files with mode
  `0600`. Empty Trash removes the folder of each deleted session (`deleteHostFiles`), and no
  other folder. Nothing else removes it.

The dependency direction is one way. The agent depends on the Agents package for the runs, on the
Router for the sessions, and on the ACP wire package for the types, the trace validator and the
Markdown renderer (`ACPMarkdown`). None of these packages depends on the agent.

- **The owner of a session.** `ConnectionTable` holds one row for each connection, the owner and
  the starter of each session, and the hold of each hot resume. `recordStart(of:by:)` makes the
  connection of `session/new` or `session/fork` the owner. `take(_:by:holding:)` moves the owner
  on `session/resume` (D120 c). `owner(of:)`, `path(forSession:)` and `route(forSession:)` read
  the owner along the lineage, so a nested session has the owner of its nearest ancestor that has
  one. The owner is a rule for OUTBOUND traffic only: each update and each request for the user
  goes to the owner. No handler compares the connection of an inbound request with the owner
  (D11). Each connection that knows a session id can call each method on it, also a connection
  with the trust `external` and also on a nested session; `requirePermitted(_:on:)` reads the
  methods of the session, not the caller. This is a decision of the user (2026-12-07, "Keep it as
  today"). The README section "Design decisions" says its effects for the old owner after a take.

Tests prove this in process. The suites (for example `SubagentCancelTests`,
`SubagentSessionsReplayTests`, `ChildSessionProjectionTests`, `RedriveInterruptedRunsTests` and
`HotResumeTests`) use the scripted model, and they run the agent in the test process. A test spawns
a child process only when the subject is a process: a signal, an exit code, the stdio framing of
the shipped binary, the arguments of the command line, or the shell tool.

## Forks

A fork (D205) is a root ACP session with a copy of the history of its source up to a cut. The
Router maps the cut, and the agent builds the fork with its own surface and serves it as each
other root session. All of it is in `Sources/FoundationModelsACPAgent/Agent/`.

- **The handler.** `SessionFork` serves `session/fork`: the checks, the map of the cut in
  `_meta.sah.forkCut` to a turn (`SessionForkPoint`), the call of
  `RouterSessionDirectory.fork(_:)`, and the refusals. The fork gets the MCP servers and the
  additional directories of the request only; an omitted list gives none, as ACP states. The
  handler keeps that surface and the copied history in the agent for the launcher, by a new id
  of the request (`ForkLaunchID`). It sets that id as a task local around the fork call. The
  Router calls the launcher in the task of that caller, so the launcher reads the id of the
  request that it builds. A fork of the `sessions { fork }` mutation (of the `graphql` tool or
  of the `sessions` endpoint) runs in another task and has no id. Before the fork call the handler records the folder of the fork in
  the project store, so a failed save makes no fork. When the handler cannot open the fork that
  the directory made, it closes the fork before it gives the error, so no live fork stays.
- **The launcher.** The directory calls `AgentSessionLauncher.forkSession(_:)` after it mapped
  the cut, and before it registers the fork and mails its first prompt. `SessionForkLaunch`
  builds the fork there: it records the agent of the source for the fork, composes the surface
  (the surface of the `session/fork` request, else the MCP servers, the directories and the user
  presence of the source for a fork of the `sessions { fork }` mutation), calls `SessionLaunchForkRequest.makeFork(tools:additionalDirectories:)`
  one time with the tools and the additional directories of that surface, writes the history
  file of the fork (also an empty one), and puts the fork in the session table. The Router
  writes the directories to the `index.md` record of the fork, so the record holds them from the
  build and after a restart. So the first prompt runs on the surface of the agent, and a
  `session/resume` of the fork takes the live fork: nothing stops and restores it.
- **The turns.** The projector of each session records each delivered mail and the end of each
  answer in the retained history (`MailDeliveryRecord`, history only: no client gets them, and
  a replay leaves them out). `SessionForkHistory` counts the turns from these records with the
  rule of the Router: one turn for each delivered mail of a user message or of a message of
  another session, in the order of delivery. It rounds a cut to the edge of a batch, never cuts
  past the start of the answer that runs, and cuts the retained history at the same turn: a user
  message moves to its delivery in the copy. A fork with no `session/fork` request gives no cut
  to the agent, so `SessionForkLaunch` reads it from the transcripts. A fork at the calling tool
  call (`SessionForkCut.callingToolCall`) has the prompt of the running turn and not the calls
  of the round that forked: the copy ends before the first of these calls. Each other fork (the
  `sessions { fork }` mutation cuts at the last completed turn) copies the history up to the
  answer that runs now, and each entry when no answer runs. The projector of the source records
  the running answer and its calls in its own step, so the launcher first waits until the
  projector handled each output that the source sent. The wait has no time limit, and a cancel
  of the fork ends it. When the history then holds no call of the calling round, the launcher
  throws, and the directory refuses the fork. A history file of an earlier build gets the records
  that that build counted when it is read.
- **The restore.** A fork restores only by its own id (`restoreColdRoot`, and
  `AgentSessionLauncher.restoreSession(id:)` for the directory). The restore of a source restores
  no fork, and a run of a fork is claimed only by the restore of the fork. A model slot switch
  of a source moves each fork that the agent holds with a switch of its own, by its id
  (`ModelSlotSwitch`): the restore of the source moves only the recorded forks that have no live
  session.

The compile-time dependency direction does not change: the agent calls the session directory of
the Router, and the Router calls the agent for a fork only through the `SessionLauncher` port
that the Router declares.

## Transcript search

The transcript search (D207) finds the sessions and the turns that hold a text. All of it is in
`Sources/FoundationModelsACPAgent/Search/`.

- **The items.** `TranscriptSearchItem` is one item of the catalog: a chunk of the transcript of
  a session (`SessionSearchChunker` of FoundationModelsACP makes the chunks from the retained
  history, `SessionMergeEngine+SearchChunks`), or the session itself, with its facts
  (`TranscriptSessionMetadata`: the name, the slug, the tags, the folder, the agent, the recap,
  the last summary, the archive state and the dates). Each item gives its metadata to the
  registry (`searchMetadata`): a chunk item its kind (`from`), its author, its date and a
  reference to its session with the role `parent`; a session item the facts of its session.
  A chunk item takes the tags, the folder, the agent and the archive state from its session
  (`keysFromParent`); the index gives the parents to the searcher at each load and change.
- **The index.** `TranscriptSearchIndex` is a public actor over one `MetadataSearcher` of
  FoundationModelsMetadataRegistry. The registry is the engine: it parses and applies the query
  (with the default query `not:archived -from:thought` of the catalog), ranks, pages and groups
  the chunks by their session. The index has no store, no query parser, no filter, no ranking,
  no score and no embedding of its own.
  The searcher keeps its catalog and its vectors in the folder of the index with the persistence
  option of the registry (`CatalogPersistence`, with the model id of the `embedding` slot), and
  the index keeps no other file. The init only keeps its arguments. The host calls `load()`
  one time after the init: the load makes the searcher, reads the stored items with no embed
  (`MetadataSearcher.items()`) and makes the list of sessions from them. Each other method waits
  for the load, and starts it when no call started it. `RoutedACPAgent.init` loads the index of
  the agent, and the Mac app loads the index of its client folder. A stored catalog of an
  old format, of another model or that is damaged is dropped (`.storedCatalogDropped`), and the
  next changes build it again. Each change gives the searcher only the items that changed
  (`update(upserting:removing:)`). The diagnostics of the registry are logged with
  `ACPAgentTelemetry`. The agent holds one index over `AgentHome.serverSessionSearchDirectory`
  (`RoutedACPAgent.transcriptSearchIndex`). The Mac app makes a second index over
  `AgentHome.clientSessionSearchDirectory`. Only one index may use a folder at a time. The
  shutdown of the agent waits until the updates applied each change and the index saved it.
- **The updates.** `TranscriptSearchUpdates` keeps the index of the agent current. The agent
  gives each change with no wait, and one task applies the changes in their order
  (`TranscriptSearchApplier`), so a turn never waits for the index and a later change never
  comes before an earlier one. A failure is logged, and the next change goes on.
  - After each write of a history file (`writeHistory(of:)` at the end of a prompt, of a mail
    turn and of `session/close`, and the copy of a fork in `SessionForkLaunch`), the history goes
    to the index: its chunk items and its session item, with the summary of the session
    directory.
  - The updates read the events of the session directory. `factsChanged` (a rename, the tags,
    the recap) gives the new session item only. `archived` and `unarchived` give the session item
    that the directory reads. `started` of a session with a history in the session table gives
    its history: the directory registers a fork after the write of its copy, so the fork is
    indexed as its own session with its live facts. `waitUntilApplied()` includes each event that
    the directory sent before the call, so a rename directly before a quit is in the index.
  - `session/delete` removes the items of the session, and of each session recorded inside its
    folder (a fork records in the folder of its source).
- **The reconcile.** At launch, a task with a low priority reads the working folders of the
  project store. The host gives the rule "this folder is readable now" as a closure
  (`readableFolder` of `RoutedACPAgent.init` and `ComposedAgent.compose`; the default reads each
  folder). The reconcile reads nothing in a folder that the rule refuses, and the items of its
  sessions stay. For each other folder it reads the recording root from the settings of the
  folder, the record (`index.md`) and the `session-history.json` of each session folder, and gives
  the items of each session in one change. The index starts from its stored catalog, so the
  reconcile gives the searcher only the changed items. It removes the items of each session of
  the folder that has no history file, also a session that was deleted while the agent was off. It reads no summary of the session directory, because that read
  reads the recording root of each project. The facts of the session item come from the Router
  function that turns a record into a summary (`SessionSummary.init(record:)`), so the name and
  the slug follow the one rule of the Router. There is no rebuild command and no setting (D187).
- **The search and its session ids.** A session id of the index can be any string (the ACP
  `SessionId`), because the client index of the Mac app holds the sessions of other ACP agents,
  whose ids are UUIDs or other strings. `TranscriptSearchIndex.search(_:)` with a
  `TranscriptIndexSearchRequest` (a `SearchQuery` of the registry, an optional filter
  `SearchQuery` that only tests, and the sessions that the caller can see) gives a
  `TranscriptIndexSearchPage` of `TranscriptIndexSearchResult` values, each with its
  `SessionId`. The filter and the access rule go to the registry as `filter:`, `visible:` and
  `canSeeTarget:`. With a preferred folder, each list is two searches, that folder first, with
  one cursor (`TranscriptSearchCursor`, tied to the preferred folder and to the filter). The
  one search port of Multitool (`SessionQuerySearcher`, `SessionQueryRequest`,
  `SessionQueryPage`) uses ULIDs: its overload `search(_:shownSessions:)` searches only the
  shown sessions whose ids are ULIDs, and gives the ULID of each session. The agent
  (`AgentTranscriptSearcher`) uses that overload.
- **The changes for Spotlight (D207 (i)).** `TranscriptSearchIndex.changes()` gives each
  subscriber its own `AsyncStream` of `TranscriptSearchChange`, after the index applied the
  change: `.indexed` with each turn (`TranscriptSearchTurn`: the session, the turn index, the
  date and the text of each chunk with its kind, and the title of each tool call on each piece
  of that tool call) of a session whose chunks changed, and
  `.removed` for a session that it removed. The index emits in `index(_:removing:)`, so a turn,
  a fork, a delete and the reconcile each give their changes. A new session item (a rename, an
  archive) gives no change. `turns(of:)` and `allTurns()` give the same turns from the items.
  Each stream keeps the changes that its subscriber did not read, and a newer change replaces the
  waiting change of the same kind of the same session (`TranscriptSearchChangeFeed`, a
  `SubscriberFeed` over `SubscriberBuffer`). So a slow subscriber never stops the index and loses
  no state, and the changes that wait are at most two for each session. This package does
  not import Core Spotlight: the app writes the items and selects the kinds (Q71).
- **The host reads the server changes (^twh8ceh).** The index of the agent stays internal.
  `RoutedACPAgent.transcriptSearchChanges` and `ComposedAgent.transcriptSearchChanges` give a
  `TranscriptSearchChanges`: a public struct over that index with `changes()`, `turns(of:)` and
  `allTurns()` only. The struct holds the index privately, so the host cannot cast it back to the
  index, and cannot call `index`, `update`, `remove` or `load`. The Mac app reads this value for
  the Spotlight items of the sessions of the server, and reads its own client index directly.

The dependency direction is one way: the agent gives changes to the updates, the updates change
the index, and the index calls the registry. The index does not depend on the agent, so the Mac
app can use it alone.

## The share of a session

A share (D208) is a snapshot of a session that the host keeps. The agent makes the snapshot, and
the host saves it and gives the link. This package does not know where the host keeps a share.

- **The snapshot.** `RoutedACPAgent.snapshot(of:options:)` builds a `SessionSnapshot` of
  `ACPMarkdown` from the transcript updates of the Markdown export (`SessionTranscriptExport`).
  The export and the snapshot use one read of the retained history, and a session with no
  history gives the same `noHistory` error. `RoutedACPAgent` and `AgentTranscriptExporter`
  conform to the public `SessionSnapshotSource`.
- **The sharer.** The host gives its share calls as a `SessionShareHost` to the initializer of
  `RoutedACPAgent` (or to `ComposedAgent.compose`). The agent gives each `sessions` tool a
  `HostSessionSharer` over them, through `CatalogContext.sessionSharer`. Its source is an
  `AgentTranscriptExporter`, which holds the agent weakly, so the sharer makes no cycle.
- **The turn ends (Keep Updated).** `RoutedACPAgent.turnEnds()` gives each subscriber the id
  of the session at each prompt end and at each end of a turn that a mail started, after the
  write of the history (`SessionTurnEnds`). The host updates a share with Keep Updated on; the
  agent does not. The stream and the transcript search changes use one feed type
  (`SubscriberFeed`).

## The import of a session of another agent

An import (D209, D212) copies a session of Claude Code or Codex into a new session of this
agent: the continue of an external session. The scan is in
`Sources/FoundationModelsACPAgent/Import/`. The readers of the session files are in the
`ACPImport` target of FoundationModelsACP, and the protocol is the `ExternalSessionHost` of
Extras.

- **The roots.** The host gives the folder of each source agent that it can read as
  `importRoots: [ImportSourceAgent: URL]` to the initializer of `RoutedACPAgent` (or to
  `ComposedAgent.compose`). The `acp-agent` CLI gives `~/.claude` (or `CLAUDE_CONFIG_DIR`) and
  `~/.codex`. A source with no root is in the `unreadableSources` of each page, and a continue
  of a session of it gives `ExternalSessionError.sourceUnreadable`. The host replaces all the roots of the
  running agent with `setImportRoots(_:)` of `RoutedACPAgent` or `ComposedAgent`
  (`AgentSessionImporter.replaceRoots(_:)`): a sandboxed app gets the access to a root after
  the launch. A root that changed or is gone loses its entries and its index file.
- **The index (D212).** `ExternalSessionIndex` (an actor) keeps one small entry for each
  session file (`ExternalSessionSummary` of Extras), with no count of the turns. Step A finds
  the files with directory reads (`ImportSourceLayout`: `projects/*/*.jsonl` for Claude Code,
  `sessions/**/rollout-*.jsonl` and `archived_sessions/` for Codex) and opens no file. Step B
  reads the metadata windows of each file with the bounded reader of `ACPImport`
  (`metadata(from:)` over `FileByteSource`, at most 384 KB of a file, never the full file).
  Four worker tasks at the utility priority take the files from a read queue with two levels
  (`ExternalSessionReadQueue`): the project folder that a client asks for now, then each other
  file, each level the newest first. The actor does no file I/O in its own isolation, so a
  query never waits for a read or for the build. All the file I/O goes through the seam
  `ExternalSessionFileSystem` (`LocalExternalSessionFileSystem` in the agent, a fake in the
  tests).
- **The index file and the watch.** The index writes `external-sessions/<source>.jsonl` in
  `AgentHome.local` (`AgentHome.externalSessionIndexDirectory`) after each 500 new entries and
  at the end of a build, with an atomic replace, and loads it when a root starts. The first
  line has a format number; a different number or bad bytes cause a new build, with no error.
  The one folder watcher of the host (`HostFolderWatcher`, with its own grouping latency) gives
  the changed files of each root: the index makes no stream and has no latency of its own. A changed file is
  read at most one time in 30 s, a grown file whose head the index knows gets a read of its
  tail only, and a file that is gone loses its entry. A root with no watch gets a find when a
  client asks, at most one time in 30 s. The index gives the query (`externalSessions(_:)`)
  and the change stream (`externalSessionChanges(folder:)`) of `ExternalSessionHost`. A query
  with a folder takes the project key from the `realpath` of the folder, as Claude Code does.
  The shutdown of the agent stops the index (`stop()`): no new find, read, watch or timer
  starts, and the index writes the entries that it did not write yet.
- **The host.** `AgentSessionImporter` (a struct) is the `ExternalSessionHost` of the agent
  (`AgentSessionImporter+ExternalSessionHost.swift`): the query and the changes read the index,
  the updates read one file as a stream, and `continueExternalSession(_:)` is the copy. The
  query never reads a session file and never waits for the index.
- **The wiring.** The agent keeps one importer (`RoutedACPAgent.sessionImporter`) and gives it
  to the `sessions` tool of each session through `CatalogContext.externalSessionHost`. The tool
  gives it to the `sessions` endpoint of the directory, beside the exporter, the searcher and
  the sharer.
- **The copy.** `copySession(of:folder:name:)` checks the agent and the folder of the new
  session, and finds the source in the index by its id or its path (a miss runs a find of the
  root first). `continueExternalSession(_:)` changes each `AgentSessionImportError` that has a
  case of `ExternalSessionError` to that case: `sourceUnreadable`, `folderUnavailable` and
  `unknownSession`. It reads that one
  file whole with the
  `ACPImport` reader, and makes the model transcript of its updates (`ImportedTranscript`: a
  prompt for each user message, one response for each turn, a tool call as a short text with
  its diff as a unified diff (`ImportedDiff`) and its output, no thought). It gives the
  transcript to `RouterSessionDirectory.importSession(_:transcript:)`, which writes the
  recording of a new root session with the origin `import` and the provenance
  (`importedFrom`), and applies the next free name. The importer then gives the updates to
  its `ImportedHistoryStore`. The store of the agent (`AgentImportedHistoryStore`) writes them
  as `session-history.json` with the writer of a fork (`SessionHistoryFile`), and gives the
  history to the transcript search index. When that write fails, the store removes the folder
  of the new session.
- **The target of the write.** The Router directory asks the launcher of the agent for the
  model and the configuration of the import (`AgentSessionLauncher.importTarget(for:)`, in
  `Agent/SessionImportLaunch.swift`). The agent composes the session as `session/new` does,
  takes the handle of the start slot of the agent, and builds the configuration with
  `RoutedLLM.budgetedConfiguration`, the same function that `makeBudgetedSession` uses. It
  then shuts the surface down: no session is live after an import. A later `session/resume`
  restores the recording with the normal cold restore, which gives the instructions of the
  agent.

## Settings

The agent settings live in memory in one `SettingsStore` (in
`Sources/FoundationModelsACPAgent/Configuration/`). The store keeps one tree for each level: the
user level and the session level of each working directory. Each level has its own
`config.yaml`. The `settings` GraphQL endpoint and the `settings` tool (in
`Sources/FoundationModelsACPAgent/Settings/`) read and write the store through `SettingsEngine`.
The endpoint does not read the files. The store does.

- **A change of the store.** A `set` or a `clear` changes the tree of a level, checks the merged
  result, writes the file, and sends and logs a change with the key path. When the file of the
  level or the changed text does not parse, the store refuses the change. The message of that
  refusal is the message of the parser with no line of the parsed text, as for a load error,
  because a rendered line can hold a secret value.
- **An outside write.** The store watches each file that it read. When a file changes from
  outside, the store reads it again, and sends and logs a change with no key path.
- **A bad outside write.** When the new text does not read, render or parse, the level keeps its
  last good values. The store keeps a load error for the level (`SettingsLoadError`): the file
  path, the line, and a message. The `problems` query gives it. When the load error starts,
  changes or clears, the store sends and logs a change with no key path. The load error never
  holds the text of the file, because the file can hold a secret. A parse error gives the message
  of the parser with no line of the parsed text, and a render error or a read error gives a fixed
  message.

- **The address of a secret (card ^m9df7c5).** `SecretAddressBook` (in
  `Sources/FoundationModelsACPAgent/Configuration/`) is a file of the local root of the home,
  not of `config.yaml`. It holds, for each entry with a `keychain:` reference, the address of
  the entry at the last write of a person (`SecretAddressEntries` reads the entries of the
  merged levels). `ConfigurationLoader` resolves a reference only for a recorded entry and
  address (`SecretReferenceGuard`). The store records a write only when the call is a write of
  a person (`SettingsPersonWrite`, a task local): the `settings` endpoint sets it from the
  viewer of the call, and the GraphQL tunnel sets it for each group of a call.
  `SecretAddressFirstUse` holds the policy of the first record of a home. The first new root
  session sends the notice of that first record (`SecretAddressNotice`), and `doctor` lists the
  record (`SecretAddressDoctor`).

- **The recap policy (D206).** `RoutedACPAgent` gives the Router session directory a recap policy
  (`RouterSessionDirectory.useRecapPolicy(_:)`): a synchronous closure that calls
  `SettingsStore.isSessionRecapOnNow(for:)` for the working folder of a session. The store keeps a
  copy of the tree of each level that it holds under a lock, and changes it with each `set`,
  `clear`, reload and stop, so the closure reads the merged `sessions.recap` value from any thread
  with no hop to the store. A level that the store does not hold yet is read from its file. When
  the read fails, the closure logs a warning and gives `true`.

The dependency direction is one way: the endpoint depends on the engine, and the engine depends on
the store. The store does not depend on the endpoint. The Router does not depend on the store: it
calls the closure that the agent gave it.

## Profiles

A model profile is a file, `profiles/<name>.yaml`. `ProfileStore` (in
`Sources/FoundationModelsACPAgent/Configuration/`) sits beside `SettingsStore`, with the same
layers and folders: the project layer of a working directory, then the user layer, then the
marketplace layer (D226). The library has no compiled profile. The marketplace layer
(`ProfileMarketplaces`) is the `profiles` folder at the root of each marketplace of the merged
`tools.marketplaces` list (`MarketplaceLayer.profilesDirectory` of FoundationModelsMarketplaces: the `profiles`
folder of a git snapshot, or `<folder>/profiles` of a `file://` folder, `<folder>/<path>/profiles`
when the source has a `path`; it is not the layer root, which is `<folder>/skills` for a `file://`
folder with no `path`), read from the skills marketplace cache through the
`MarketplaceStore` of FoundationModelsMarketplaces (the same store shape and cache as the skills of each session); it
holds the default profiles `large`, `medium` and `small` of the skills repository, and it is
read-only. The first layer that has a name wins, as a whole file. `ProfileFile` decodes one file as
Router's `ProfileDefinition`, with the name of the file as its name. The file must have a `standard`
key, because Router has no default standard model: a file without one is the error
`ProfileFileError.noStandardModel`. Each other key that the file leaves out takes the default of
Router's `ProfileDefinition`; no profile file is the base of another. The key `requires` is the lowest agent version that can load the file
(`AgentVersion`, a semantic version compare with `RoutedACPAgent.buildVersion`); `ProfileLayers`
does not list a file whose `requires` is higher, and the `models` endpoint gives a finding for it
(`diagnostics`). Each entry of the marketplace layer has the id of its marketplace
(`ProfileEntry.marketplaceId`): the `provenance.id` of the `MarketplaceLayer`, which is the `id` of
the marketplace in the marketplace registry. The endpoint and the tool give it as `marketplaceId`.

The snapshot writer of FoundationModelsMarketplaces copies the `profiles/` folder of a git
marketplace into the snapshot. A local folder marketplace (`file://` with no `.git`, the test
fixture) is read directly.

- **The selection.** `profile: <name>` in `config.yaml` selects a profile. `ConfigurationLoader`
  reads the file of the name for the working directory of the load, thus the resolved profile
  rides in the loaded configuration, and the agent resolves it with Router at its launch.
- **The default (D203).** The marketplace states its default profiles in the `defaultProfiles`
  list of the front matter of its `MARKETPLACE.md`, from the largest to the smallest; the agent has
  no compiled list. `SettingsProfileMarketplaces.defaultProfileNames(of:projectRoot:)` reads the
  list of ONE marketplace, the default marketplace: the first marketplace of the list that the host
  ships (the builtin file and the defaults layer, `ConfigurationLoader.shippedMarketplaceSources()`),
  when the merged list still holds it and it is on. It reads through the seam
  `DefaultProfileListing`, which `SettingsFolders.defaultProfileListing` holds: the production
  value `MarketplacesDefaultProfileListing` is the one adapter point to
  `ProfileMarketplaces.defaultProfiles(of:projectRoot:)` of FoundationModelsMarketplaces, and a test
  gives a fake listing. `ProfileLayers.defaultNames(cwd:)` gives the list to the list order and to
  the `defaultOrder` of the `models` endpoint. When no layer sets `profile`, or the name is
  unknown, the load uses the first default profile that fits:
  `SettingsProfileMarketplaces.fallbackName(among:using:from:)` reads the fit of each default
  profile from a `ProfileFitEstimating` source (the router), and gives the last default profile
  when no fit can be read. With no list (before the first clone, a failed clone, an empty
  marketplace list, a default marketplace that is off or not in the list, no `defaultProfiles` key,
  or a list that names a profile with no file) there is no fallback profile (`nil`). The read is async and a load is not, so the host
  makes the choice one time before the load and gives the name to the loader and to the
  `SettingsStore`. `ComposedAgent.compose` and `RoutedACPAgent` make the first model choice with
  `SettingsProfileMarketplaces.firstModelChoice(cwd:using:launch:)`: it first syncs each git
  marketplace at launch, and gives each step to the launch sync of the host. The `config show`
  and `doctor` commands of the CLI call `SettingsProfileMarketplaces.fallbackName(cwd:using:)`,
  which makes no clone. When no layer has the selected or the fallback profile, the load gives the
  warning `noProfile`, or `noDefaultProfile` when there is no fallback profile; the profile has no
  definition (`ProfileConfiguration.definition` is `nil`, thus `isUnavailable`), and the agent does
  not start: `resolveResident` throws `ProfileResolutionError`, and the doctor gives the same error.
  No caller uses a default profile in its place.
  The commands read the fit from `ComposedAgent.makeProfileFitSource`, whose router has the cluster
  mode of the `cluster:` section of the user level, as the router of the agent has; it builds that
  router at the first fit, so making it reads no Keychain item.
- **The reads.** `ProfileLayers` reads the disk at each call, and needs no cache. The loader, the
  `models` engine, the doctor and the CLI read through it.
- **The writes.** `ProfileStore` adds, updates, saves and deletes the file of the user layer or of
  a project layer, after a decode checks it, and sends a change on its `changes()` stream. The
  `models` endpoint, the `models` tool and `acp-agent profiles` write through it. A child agent run
  cannot change or select a profile (D193, `ChildAgentRun`).
- **The findings.** `ModelsEngine.diagnostics(cwd:)` is the one list of the findings of the profile
  files, as `CatalogDiagnostic` values of Extras. `ProfileDiagnosticCode` holds the codes
  `FAILED_READ`, `UNKNOWN_KEY`, `MISMATCHED_NAME`, `DECODE_FAILURE` and `REQUIRES_NEWER_VERSION`, and
  gives the code of each `ProfileFileError` case. The query `diagnostics(cwd:)` and the
  `diagnostics` field of a profile read that list. `profileNotes` gives only the files that need a
  higher agent version, and the list has each of them.
- **The names.** `ModelsNouns` holds the one alias table of the noun `profile` and of the noun
  `model` (`NounAliasTable` of Extras, D251). The `models` endpoint reads its name rules from it,
  and the `models` tool reads the aliases of its operations and parameters from it. `saveProfile`
  and `profileNotes` are their own fields, not aliases.
- **The tool.** `ModelsTool` is an operation tool of the `Operations` product of Extras, and gives
  the `models` endpoint of the agent as a `GraphQLEndpointTool`. Its operations do not run a GraphQL
  document: they call the `ModelsEngine` of the endpoint, with the same input types as the
  mutations. The project layer of an operation is the folder of the session.

The dependency direction is one way: the `models` tool depends on the endpoint and its engine, the
engine and the CLI depend on the store, and the store depends on the settings folders. The store does
not depend on an endpoint.

## Marketplaces

The marketplace engine and the `marketplaces` endpoint are in
FoundationModelsMarketplaces. This package gives them the list, the cache folder and the sessions.

- **The lists.** A list is in one level of the `SettingsStore`: the USER level, or the project level of
  a working directory. `SettingsMarketplaceSourceStorage` is the storage of one level. It reads and
  writes only the file of that level. A file that does not load is an error, and not "no list".
- **The stores.** `MarketplaceStoreTable` holds one `LiveMarketplaceStore` for the USER list, and one
  `FolderMarketplaceStore` for each working directory of a session. `FolderMarketplaceStore` selects
  the list in force and has the rules of a project write. This package has no such rule. The table
  calls `load()` after a change of a settings file, and it starts the store of the USER list for a
  folder with no project list.
- **The lease.** Each session takes a `MarketplaceLease` of its working directory. The skills, the
  agents and the `marketplaces` endpoint of the session use the store of the lease. The last session of
  a folder stops its store. The shutdown of the agent stops the store of the USER list.
- **The automatic pass.** The first start of a store reads the remote heads. Each later session start
  does this again in a task that the table owns, thus the session does not wait for the network and its
  end does not stop the pass. The shutdown cancels the passes and does not wait for their end, thus a
  remote that hangs does not hold it.
- **The endpoint.** Each folder has one `MarketplacesGraph` over its store, with the scope of the session
  folder. `RoutedACPAgent` gives no `marketplaces` endpoint, thus a call needs a session.
- **The group.** `ToolCatalog.makeMarketplacesGraph(skills:)` gives the `MarketplacesGraph` of the
  lease of a session. It has no model tool (Marketplaces step 5): `CatalogMounts` mounts its group,
  so the session and each agent run reach it with the `graphql` tool, and the tunnel reaches the
  same group (`SessionSurface.registryGraphQLGroups`). The endpoint reads the `ToolContext` of each call,
  thus an agent run gets `CHILD_RUN` for each change. The `skills` tool gets no marketplace list. `SettingsEngine`
  refuses the same change from an agent run: the `SettingsStore` compares the list that the level
  stores at `tools.marketplaces` and at the old key `tools.skills.marketplaces`, before and after
  the change. Thus a write of `tools` or `tools.skills` cannot go around the refusal, and cannot
  store a list that applies later.
- **The profiles.** `ProfileMarketplaces` reads the cache with no session, because the model choice and
  the CLI have none. The cache has its own data for each project list, thus a read gives the folder of
  the project when the project layer holds the list. At launch the USER list syncs through a
  `MarketplaceStore`, and a project list through a `FolderMarketplaceStore`. A read of the profiles holds
  no snapshot, thus it reads again one time when a sync changed a snapshot during the read.
- **The doctor.** `MarketplacesDoctor` shows each damaged `state.json` of the cache. It changes nothing.

## The start schema of `sah`

The agent has one GraphQL schema, of the endpoint `sah` (`ComposedGraphQLEndpoint` of Multitool). It
composes it one time, before a session exists (`Agent/StartComposition.swift`), so the schema does
not change with the live sessions.

- **The groups.** Each package gives a schema-only form of its group (`schemaOnlyGroup()`): the same
  schema, field marks and name hints as the live group, with no store. The agent's own groups
  `settings` and `profiles` have the same form. A session tool factory (`SessionToolFactory`) is one
  value with the schema-only group of its tools and the closure that makes them, so a registered
  factory is always in the start schema. A registration after the first connection throws
  `START_SCHEMA_CLOSED`.
- **The store of a call.** `Agent/StartCompositionCall.swift` binds the live groups of a call in a
  task local (`CallGroups`): the groups of the agent itself, and the groups of the registry of the
  session of the call. With no session, only the server-scope groups bind, and the composer gives
  `SESSION_REQUIRED` for a session-folder group, from the scope of the group. The groups of the
  agent itself are `settings`, `profiles`, `snapshots`, `mcpServers` and `sessions`, so a client
  reads and follows each one before the first session exists. For `sessions`, the agent holds the
  one endpoint of its session directory, which the `sessions` tool of each session shares.
- **The check of a document.** Before the composer, the tunnel refuses a document with
  `OverlappingFields`: one response key that names two fields, a document or a variable over a limit
  (`GraphQLDocumentLimits`), a string that does not end, two operations of one name or an anonymous
  operation beside another one (the engine ends the process when it validates one definition two
  times), a definition of the type system (the engine force-casts it), and an empty string in a
  variable where an enum can go. The same check is on each other door of a document of a model or of a client: the
  model tool `graphql`, `tools.graphql` of a snippet, the `settings` tool, and a direct call of the
  `settings` or `models` endpoint (`KnownCallerGate`). A group field adds one level of depth to a
  document of its package. Multitool has its own limits inside the composer.
- **The gate of a call.** The rule gate of the session (or of the process), the child-run test, the
  folder check (`AgentFolderCheck`) and the person mark of the viewer apply to each group. The
  composer asks the folder check first, for each call that names a session: for every group that
  the call selects or searches, with the server scope too, and for `sah` when the call selects no
  group. So a viewer that cannot see the folder of the session gets `NOT_FOUND` and reads no rule
  of that session.
- **The tunnel.** The `_sah/graphql/*` methods (`Agent/GraphQLTunnel.swift`,
  `Agent/GraphQLTunnelSubscription.swift`) run each request on this one endpoint. A request names
  no endpoint, and its document selects a group. A call of a connection that is not in the
  connection table gets `UNKNOWN_CALLER`, and a session that the call cannot reach gets
  `NOT_FOUND`. The endpoint of a top-level tool that has no group is not in the tunnel.

## The rule gate

The deny rules of FoundationModelsRules stop work before it runs (card ^bvb4ck3). The code is in
`Sources/FoundationModelsACPAgent/Agent/` (`AgentRules`, `RuleGateHook`, `RuleGateWork`, the
tunnel) and in `Tools/` (the catalog context and the surface).

- **One checker, one gate for each session.** `RoutedACPAgent` holds one `RuleChecker`: its judge
  (`RuleJudge`) asks the `decision` slot of the resident profile one yes-or-no question for each
  candidate rule (`profile.decision.makeSession(state:)`), with the state limit of that slot
  (`RoutedDecider.maximumStateTokens` through `DecisionStateLimit(modelCap:)`: no cut, a cap, or
  unusable at 0) and no token budget. A test gives its own `DecisionModel` through
  `ruleJudgeModel`. The composition of a session makes the rule
  book, the `RuleGate` and the `rules` operations (`RulesTool`) before the surface
  (`makeSessionRules`). The operations are no model tool: the registry mounts their group `rules`,
  and the tunnel reaches that group (`registryGraphQLGroups`). The gate goes into the catalog
  context and stays on the `SessionSurface`. A nested session reads the gate of the
  surface of its parent. `processRuleGate` is the gate of a call with no session.
- **Three ways in, one gate.** `RuleGateHook` is a hook visitor on the dispatcher of the agent: it
  checks each `PreToolUse` and blocks a denied call. The Multitool registry of the session gets
  `RuleGateWork.innerCallCheck(gate:lookup:runShell:)`, so each call inside a `runCode` snippet is
  checked with the arguments that it runs with. The sandbox globals of a snippet that read or change
  something (`status`, `cancel`, `notify`, `progress`, `fullText`) pass the same check. The GraphQL
  tunnel gives `SecretArgumentRedaction.FieldCheck` around `RuleGateFieldCheck` to the gate of each
  call of `sah`, and the composer runs `GraphQLGate` of Extras on each group before any group runs.
- **The work of a call.** `RuleGateWork` only tells Rules what a call is: its tool, its op (resolved
  with the aliases of an operation tool), its arguments, its facts and its app parameters. Rules
  decides the verdict.
- **What a call can do, fail closed (cards ^jnmg5gs, ^1rs9t06).** A call whose operation does not
  resolve, at the top level or inside a snippet (`InnerCall.isUnresolved`), has each fact
  (`RuleWork.unknownFacts`). A shell command has each fact too. The judge reads the arguments of a
  shell call as the call gave them, and each command that the call gives, under each alias and in an
  `arguments` wrapper, is a command of the action. A GraphQL
  subscription, and a document that does not parse, have each fact.
  A tool call that resolves no operation has each fact, `read` too, so no `actions` hint of a rule
  drops it.
- **Each marked field.** A deny rule on an operation refuses each field of `sah` whose mark names
  the operation, also a read. The one exception is a change of a rule, which gets only the fixed
  checks of Rules.
- **A JSON text that no reader may read.** The hook, the inner call check and the field check refuse
  a JSON text with a key two times in one object, a zero byte or too many levels
  (`ModelJSONText`, over `JSONTextCheck` of Multitool). JSON becomes a GraphQL `Map` with the
  one-pass decode of Multitool.
- **The reads of the `sessions` tool.** The tool asks the rule gate about each read of content that
  a direct call gives (`SessionsTool.checkingContentReads(with:)`). A session that a call names by
  a short id or a slug is not proved, and the judge reads that it can be any session.
- **No secret value in the work (D100 (d), card ^ydpf5mm).** The gate gets the raw call before the
  door of Multitool, which refuses a secret value of a model (`SECRET_VALUE_REFUSED`). So the
  hook and the field check (`SecretArgumentRedaction.FieldCheck` around `RuleGateFieldCheck`, in
  the catalog, the `settings` tool and the tunnel) read the arguments through
  `SecretArgumentRedaction`, the one redaction of the agent. It calls `SecretArgumentPaths.redact`
  of Multitool, so the list of the secret paths stays in Multitool. Multitool redacts the arguments
  of an inner call itself before the check, and keeps each text of a built-in verb, so that a rule
  reads the whole command. No secret value goes to the judge, to the reason of a denial or to the audit. Each router of the
  agent gets `AgentHooks.routerSetup`, so the arguments of each tool event (`PreToolUse`,
  `PreToolResult`, `PostToolUse`) are the same redacted view; the tool itself gets the arguments of
  the model. The transcript keeps the model's own text.
- **A call that no rule can check (card ^s8gz3tc).** The redaction puts its mark in the place of a
  text when the text names a field of a secret value and it cannot read the text, for example a
  snippet or a shell command of the model. When a mark can hide a text that a rule needs
  (`SecretRedaction.hidesText`, `InnerCall.hidesText`), the rule gate fails closed: each of the
  three ways in always refuses the call with `SECRET_FIELD_UNREADABLE`. The built-in rules count as
  the rules of the user do: else a hidden text would get past them. The composer of `sah` redacts
  the arguments of a group that takes secret values before the checks of the host, also for a call
  of a person, so for such a group the field check refuses a field with the mark outside the place
  of a secret value.

The dependency direction does not change: the agent depends on Rules, Extras, Multitool and Hooks,
and none of them depends on the agent.

## Schedule firings and the agent of a session

A firing of a schedule opens a root session with no client (cards ^mjb8t4v, ^7d5gpam). The code is
in `Schedules/` (`ProcessSchedules`, `DirectoryScheduleSessionHost`) and in `Agent/`
(`SessionRootLaunch`, `SessionAgentResolution`).

- **The shared starter.** `ProcessSchedules` owns the schedules of this Mac. A firing goes through
  the `ScheduleSessionStarter` of FoundationModelsAgents: it reads the agent of the schedule from
  the current catalog, applies the rule of the folder, and sends the `notify` mail. We keep no copy
  of it. Only two steps need the host, and `DirectoryScheduleSessionHost` does them over the
  `SessionDirectory`: it opens the new root session, and it sends the mail to an open session. The
  mail is a user message with the client id `schedules`.
- **The root launch.** `SessionDirectory.start(_:)` calls
  `AgentSessionLauncher.launchRootSession(for:)`. The agent composes the session as `session/new`
  does (`composeSession`, `makeRootSession`), and mounts it with no owner and with the user
  presence `headless` (`activateSession`): no client can answer a question of the session, so each
  question gets the cancel answer at once. A client can take the session later with
  `session/resume`, and the session list shows it as each other session. A firing with no folder
  gets a new empty folder, `<local>/schedules/folders/<schedule id>/`.
- **The result of a firing.** The run ends at the first `idle` after a state with work. Its result
  is the full text of the last reply of the session (`RouterSessionDirectory.lastReply(of:)`), and
  not the cut summary of the session.
- **An agent that is off is refused.** The catalog also holds an agent that the user turned off
  (`isEnabled` false). `SessionAgentResolution.catalogAgent` takes the rule of Agents
  (`AgentCatalog.sessionAgent(named:)`): `default` gives the default agent, and another id gives an
  agent that is on and that a user can start. The rule holds for each path to a session agent: the
  `agent` option of `session/new`, a root launch and a schedule firing. A restore of a session whose
  recorded agent is gone, or is off now, gets the agent of a new session, with a warning in the log.

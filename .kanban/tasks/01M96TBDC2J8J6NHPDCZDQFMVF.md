---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fva6b1q6pvhkf1jk97bya2
  text: 'TRIAGE 2026-12-10: READY — the upstream parts are in: Router has `toolOutputFolder` (`Router.swift:127-133`, `Router.ToolOutputFolder`), and Extras `ToolContext`/`ToolMounting` have it. origin/main has no `toolOutputFolder` and no `tool-output` folder (git grep finds none in Sources), and there is no commit with ^zdqfmvf.'
  timestamp: 2026-12-10T11:27:13.761708+00:00
- actor: wballard
  id: 01m9n3sj215w9wnxtya7c9hsqq
  text: 'Landed on main (f518c3ad): AgentHome.toolOutputDirectory(of:session:) and toolOutputFolder; given to Router in makeLiveRouter and EchoModel.makeRouter; Empty Trash (deleteHostFiles) removes only the folder of each deleted session, error logged by type only. The tools make the folder 0700 and files 0600 (Extras contract). Child gets own id by Router. Tests: ToolOutputFolderTests.'
  timestamp: 2026-12-12T12:31:38.049286+00:00
position_column: done
position_ordinal: ffffffffff8a80
title: The agent gives each session a local folder for large tool outputs
---
## Why
Design of the coordinator (2026-12-06; Skills 01M96T4P0G8JMV59EN5RV6MEVW, Router ^mthd7we). A session gives its tools a folder for outputs that do not fit the text budget of the model. Router gets a new argument of its public init: `toolOutputFolder: (@Sendable (_ sessionID: ULID, _ workingDirectory: URL) -> URL?)? = nil`. Skills, Multitool and FoundationModelsACP write there.

## Waits for
The commits of Extras (`MountSite` and `ToolContext` have `toolOutputFolder`) and of Router. The coordinator sends the ids.

## Decision of this package (sent to the coordinator)
The folder is `<local>/projects/<project key>/tool-output/<session ULID>/`: `AgentHome.projectStateDirectory(of:)` plus the two names. It is not in the recording root, because that root is in the project folder by default, and the project folder can be in git or in a synced folder.

## Work
- [ ] `AgentHome` has the function for this folder, and each place that makes a `Router` gives it: `ComposedAgent.makeLiveRouter` and `EchoModel.makeRouter`.
- [ ] A child session gets the folder of its own id.
- [ ] The delete of a session removes its own tool output folder, also for a session that is not open. It removes nothing of another session. A failure is logged with no path and no content.
- [ ] There is no removal at start and no age limit. An earlier removal waits for the decision of the user on the lifetime of the shell log.
- [ ] The folder has 0700 and its files have 0600 from the first moment.
- [ ] Tests with a temporary home, and docs. The full `swift test` is green.
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9by3shb23e4s5s9de2gp2ke
  text: 'HELP CARD. FILES: first READ ONLY to find the 3 descriptors (use `Benchmarks/.../DescriptorCensus.swift` of help/2x6wdc2: list the vnode/kqueue/pipe paths before and after N open+close); then the session close path where they are given back (likely Sources/FoundationModelsACPAgent/Agent/SessionLifecycle.swift `tearDownSession`, Tools/StartedSessionParts.swift `stop()`, or a store that a session opens: snapshot store, transcript files, history). If the holder is another package (Router, Skills, Rules, FolderWatch, Multitool), STOP and report the package and file:line to the lead. ACCEPTANCE: the 3 are named (kind and path); our part gives them back at the close; a census test: N session opens and closes leave the count at the base (+0 per closed session). Base: origin/main; branch `help/dbhyex5`; builds and filtered runs on the remote Macs. Overlap: lane K touches SessionSetup/ToolCatalog, not the close path; if your fix needs those files, tell the lead first.'
  timestamp: 2026-12-08T22:59:12.043850+00:00
- actor: claude-code
  id: 01m9c2tpxbhypwfymf1xadf3kn
  text: 'FOUND (Marketplaces helper, on main 353005ea): +3 per closed session, all vnode O_EVTONLY watch handles of Extras `DotfolderWatcher`: 1 × `<session cwd>/.coding`, 2 × `<user>/projects/<sha256>.md` (the project file, ProjectStore / AgentHome.swift:367). Holders (OURS), dictionaries that a session close never empties: `SettingsStore.levelState(of:)` (SettingsStore.swift:927–941, `levels[file.path]`), `ProfileStore.startWatching(cwd:)` (ProfileStore.swift:701–712, `watchers[folder.path]`), `LibraryContentCatalog` (LibraryContentCatalog.swift:331–343, `state.files`). LEAD''S CHOICE (user rule "no cache"): no session-level watch in a cache; a session-level read reads the file again; a watch exists only while a follower follows that cwd (a client''s `changes(cwd:)` stream, or a session that reacts to its folder''s settings, released by ONE `releaseSessionLevel(cwd:)` call from SessionLifecycle''s close), counted per follower; the user level stays watched. Tests: census +0 after N distinct opens/closes; two sessions on one folder; a stream''s end releases; a read with no follower opens no descriptor.'
  timestamp: 2026-12-09T00:21:37.323505+00:00
- actor: claude-code
  id: 01m9d9gq97pqgt0v15t6jy9w89
  text: 'COMING (coordinator, 2026-12-09, a named break with a window): Extras'' dotfolder watch moves onto FolderWatch: SettingsStore, ProfileStore, LibraryContentCatalog and AgentsComposition move from `DotfolderWatcher` to `stack.watch(with:)`, and the host makes ONE `DotfolderWatchService` over `HostFolderWatcher.shared` (the user''s decision: "if we are going to have a shared watcher, let''s use a shared watcher"). This card changes the SAME three stores (no session-level watch in a cache; a follower releases its watch). Marketplaces'' helper: build this card on the new watch API when its window opens, or keep the change small so it rebases; ask me before you start.'
  timestamp: 2026-12-09T11:37:44.487323+00:00
- actor: claude-code
  id: 01m9dqx5thmfhqg10kpk39bebd
  text: 'Marketplaces'' probe (on 353005ea; NOT for a commit: it uses fixed sleeps) found 3 descriptors that stay per closed session: `<cwd>/.coding` once and `<user>/projects/<sha256>.md` twice, held by the DotfolderWatcher of SettingsStore.levelState(of:), ProfileStore.startWatching(cwd:) and LibraryContentCatalog. Its method: `proc_pidinfo(getpid(), PROC_PIDLISTFDS…)` for the fd list, `proc_pidfdinfo(…PROC_PIDFDVNODEPATHINFO…)` for each vnode path; open one session (warm), take the set, open+close 3 sessions, take the set again, print the difference. The final test must read after an awaited event (no sleep), and run in an exit test (as ShellCommandDescriptorTests, 0a6f2019) so the count is exact. Help scheme ended (own repo only): this card is ours, at the dotfolder watch window.'
  timestamp: 2026-12-09T15:49:12.657042+00:00
- actor: claude-code
  id: 01m9fvae21sr0ksxfqn6f7zgfw
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — 0c493038 "fix(settings): a session level is watched only while a follower follows it (^dbhyex5)": SettingsStore `release(cwd:)`, teardown''s `releaseSessionLevel(cwd:)` (SessionLifecycle.swift:498), library and marketplaces follow/release, SessionLevelFollowTests (N opens and closes leave the watched folders at the base). ProfileStore watches only the user level (cwd: nil) on watcher/one.'
  timestamp: 2026-12-10T11:27:21.665846+00:00
- actor: wballard
  id: 01m9n23vmtc00zb42ewgtegzv4
  text: 'A session level is watched only while a follower follows it (0c493038). Tests: SessionLevelFollowTests opensAndClosesOfNSessionsLeaveTheBase and followsAndReleasesOfNFoldersLeaveTheBase. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.'
  timestamp: 2026-12-12T12:02:18.394429+00:00
position_column: done
position_ordinal: ffffffffd280
title: 'Descriptor leak: 3 descriptors stay open after each session close'
---
Measured by the descriptor census (help card ^2x6wdc2, `proc_pidinfo PROC_PIDLISTFDS`): each session after the first adds 10 descriptors and a close gives back 7, so 3 STAY for each closed session. Find which (vnode, kqueue, pipe; which folder or object) with the census of `Benchmarks/DescriptorCountBenchmarks` (DescriptorCensus.swift), give them back at the close, and add a test that N opens and closes leave the count at the base. #bug #performance
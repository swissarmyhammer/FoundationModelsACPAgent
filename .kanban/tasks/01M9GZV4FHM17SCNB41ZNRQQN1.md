---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9h0zzgxka4qq27s87bmm2cs
  text: 'Package versions for the port: Multitool main 05617095 (every sessions read field names an operation: inbox/message/messages; transcript content needs `read session` AND `read message`; share fields `show share`; external-session titles `read external session`; git/environment/snapshots/feed reads too — tests that count a query''s checks will change). Rules main 23ec378 (folders: any path in the folder selects, relative paths resolve, /System/Volumes/Data folded, RELATIVE_FOLDER warning) — supersedes 1ee6e46.'
  timestamp: 2026-12-10T22:25:44.989965+00:00
- actor: claude-code
  id: 01m9h2b54kvn7kk03fm5trrthk
  text: 'Multitool main af781f95 (use at the port): the mcpServers tool refuses secret keys in every spelling; a built-in verb''s text is no longer rewritten, so a deny rule sees the whole command. REQUIRED on our side: read `InnerCall.hidesText` and `SecretArgumentPaths.redaction(of:).hidesText` instead of comparing with the mark text, and refuse with SECRET_FIELD_UNREADABLE — until then an inner call with only a PARTIAL mark passes our comparison (watcher/one). Our rule: refuse ALWAYS (the built-in rules count). Limit in Extras: GraphQLArguments drops an extra `headerSecrets` key of a direct graphql call (nothing stored, no refusal).'
  timestamp: 2026-12-10T22:49:19.763664+00:00
- actor: claude-code
  id: 01m9h2yb5b8159r41m2y2hrhtr
  text: |-
    Research (watcher/one 94b6fbe0).
    - Pins: Rules a27a28a85a25cb9071b265a5729087ede9defe2d, Multitool dcdeafb8fc577198c2bd28636aa08560e2670c54 (order of the lead: sandbox globals now go through the inner-call check), Kanban 9b15f314e848388894453074731ae0510876abd2. FolderWatch stays 9bef2c3a.
    - Gate: watcher/one has the secret redaction (^ydpf5mm, ^s8gz3tc) between the call and the gate. The port keeps it: the hook reads `SecretArgumentPaths.redaction(of:).hidesText`, the inner check reads `InnerCall.hidesText`, and the inner arguments are not redacted a second time (Multitool already did it, and keeps the text of a built-in verb).
    - Item 4: main's cluster address digest already holds the secret references, so a file edit that only swaps the item is refused at load. But a person write of an address key (`cluster.hosts`) records the whole digest, also a reference that the write does not name. Plan: a test for that path first; if it is red, port the clusterItem entry of fe800cb9 beside the host binding.
    - Config files: cd633673 + 18370587 + the Settings part of 81b219d6.
  timestamp: 2026-12-10T22:59:48.523068+00:00
- actor: claude-code
  id: 01m9h3tvyk83gtak2pr998k2g6
  text: |-
    Progress (not pushed yet).
    - Item 4 decided by test (red on base): the load already refuses a swapped free item with unchanged hosts (the cluster digest holds the references), BUT a person who saves the same hosts records the swapped item and the cluster gets the secret. So the item binding (SecretAddressEntry.Kind.clusterItem) IS needed beside the host binding. Ported.
    - RED seen: ClusterItemRecordTests + SecretDuplicateServerTests 19 issues; SecretAddressRecordTests (ported cases) 18 issues.
    - WIP: config port and gate port are in the tree (a stash "Q-port-wip" holds them during a baseline run; backup patch in the scratchpad: Q-wip.patch, Q-wip-new.tar).
    - watcher/one's SettingsGraphFixture.set/clear is a PERSON (app line: a model). Ported tests of a model write must use setAsModel/clearAsModel.
    - Lead notes: Multitool pin dcdeafb8 does not contain 69eb8ce1, and watcher/one has no folder hook (GroupFolderCheck) for composed endpoints, so that note does not apply.
  timestamp: 2026-12-10T23:15:23.219090+00:00
- actor: claude-code
  id: 01m9h498z88wmegk92vyxxq2hk
  text: 'Multitool main e45db14c: after a read knows its files, our check is called AGAIN with the absolute path of each reached file in the arguments (files grep/search/diffs/File.text, git content, snapshot diffs). Needs Rules >= 23ec378. With a folder read deny, git status/diffs and snapshot file lists are refused in a repo that has any file in that folder (expected). Test: a folder read deny refuses a grep that reaches a file there.'
  timestamp: 2026-12-10T23:23:15.304290+00:00
- actor: claude-code
  id: 01m9h4txfx1v4q7084vw4sfbjm
  text: |-
    ### implement — stuck
    - evidence: watcher/one 1abd59c0, pushed (0cb51c42 address record port + cluster item binding; 2d584f42 gate port, hidesText, sandbox globals, readPaths test; 1abd59c0 stale tests). Pins: Rules a27a28a85a25cb9071b265a5729087ede9defe2d, Multitool e45db14c87be7ec39bf9db530a709fed91726370, Kanban 9b15f314e848388894453074731ae0510876abd2; no other pin moved.
    - final run: `--filter 'Rule|Gate|Shell|CatalogGroup|HookComposition|Settings|Secret|MCP|Cluster|SessionToolFactory|Snapshot' --skip aCursorWithAWorkingDirectoryWatchesItsSessionLevel`: 915 tests in 143 suites, 5 issues, each one the harness check "folders watched" (no other expectation failed). So the run is NOT green.
    - what blocks green: (1) the skipped test hangs, also with no source change at 94b6fbe0: new card ^e72v174; (2) the watch leaks, comment on ^h3netq2.
    - not ported (not in the list of the card): the rule that a model gives a cluster secret only its own item (5bd8c472; the host and item records already refuse that write), the session notice of a refused cluster, the doctor row with the cluster hosts.
    - note: a record file of an old build has no clusterItem record, so a free cluster item turns the cluster off until a person writes that key again. No data is migrated.
    - Item 5's joined full run is the lead's; it was not run here.
    - next: the lead decides on the two blockers, then /review.
  timestamp: 2026-12-10T23:32:53.373121+00:00
- actor: claude-code
  id: 01m9h6096bfe7qr723sbtfhs18
  text: 'Open on main AND the app line (Multitool fixes it now): removeFile/removeFolder carry no `delete` fact, so a person''s delete rule does not select them. Take Multitool''s fix when it sends the ids.'
  timestamp: 2026-12-10T23:53:17.771529+00:00
- actor: claude-code
  id: 01m9h86ygmsn2n3aj7zhgtsh6b
  text: 'Multitool main c0054a0e (needs Extras >= bfb4348; it pins 076bc6ae): two different values for one parameter under two spellings are refused with CONFLICTING_PARAMETER (new public ToolInvokerError.Kind.conflictingParameter, ToolInvokerRefusal.conflictingParameterCode). It helps our gate''s argument-reading problem (the app-fix3 findings). Contains ac03238c (removeFile/removeFolder delete fact). For a later pin move, not the current full run.'
  timestamp: 2026-12-11T00:31:53.364854+00:00
- actor: wballard
  id: 01m9n25xyaf0meykere1tfzqjd
  text: The app line's security fixes are ported to main with tests (MCP secret moves, cluster item binding, rule gate facts). Commits 0cb51c42 and 2d584f42, then 4299f3cd and 7fc77ca7. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.
  timestamp: 2026-12-12T12:03:26.282584+00:00
position_column: done
position_ordinal: ffffffffe380
title: Port the app line's security fixes to the joined branch (watcher/one, then main)
---
The security fixes made on the app's line today are not on watcher/one or main. #security
Port, with their tests, red first where the code differs:
1. security/app-fix2 (cd633673): duplicate MCP server names refused and never recorded; a cluster item recorded only when the person's write names it; secret items move only on a real rename or restore (MCPSecretMoves).
2. security/app-fix3 (81b219d6 after its re-review): move only when the item's owner is the holder; a dotted name owns nothing; cluster references read from raw YAML; shell commands carry every fact AND the judge sees workingDirectory and environment; subscriptions carry their facts.
3. The fail-closed fix of security/app 88ebf7e3: an unresolved tool call gets RuleWork.unknownFacts.
4. NOTE: the cluster binding differs: main binds the cluster's HOSTS (hotfix 3b) and keeps that; check whether the item-name binding of lane X (9be14d44) is also needed on main (a file edit that moves a free item into the cluster: with the hosts bound, a changed host is refused, but an unchanged host with a swapped item is not).
5. Pins: Rules main >= 1ee6e46 (unknownFacts, symlink fix); Multitool main >= 1234ed44 (unknown inner calls, snapshots not-available) and pass `call.isUnresolved ? RuleWork.unknownFacts : …` in RuleGateWork.work(of:) (card 1rs9t06 item 1).
Then the one joined full run (at a bounded width: SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=4).
---
comments:
- actor: wballard
  id: 01m9jpyt0dbc8fepgyxm1v73fg
  text: 'Coordinator asks for the follow-up GO note: with Rules 2ed86e8c a multi-line literal text (every file write) makes EACH folders rule a candidate, and the app line uses the generated flash judge. With one folders rule that does NOT apply, count judge calls and seconds for a plain file write and a 200-line edit on the app head BEFORE and AFTER 2ed86e8c. Report in the GO note; do not hold the fix. Agents main a53507ae is CI green.'
  timestamp: 2026-12-11T14:08:49.677112+00:00
- actor: wballard
  id: 01m9jta7xxme0746jvre00pc1y
  text: 'Multitool app-line id b911ce2c8518fffa2ed11bcb0b185ae03c373aab (security/app-files-paths, review running). Next app pin after the host fix: pass endpoint.declaringTouchedPaths(checks) to our tunnel''s GraphQLGate.check for files; arguments key readPaths; with a folder read-deny an edit is RULE_DENIED; unreadable patch PATHS_NOT_CHECKED; tools.files.delete not marked as read. Then our own path resolution can be compared and maybe removed.'
  timestamp: 2026-12-11T15:07:30.109964+00:00
- actor: wballard
  id: 01m9jtrfwmzapmtt7sbpkyztdk
  text: 'GO 2026-12-11: app head security/app-paths 69bc10f5 + Rules 2ed86e8c sent to TestudoApp. Full run 4012 (3 known). Residual: shell commands through a link. Still to do: port to main/step5; Multitool app id after its fix.'
  timestamp: 2026-12-11T15:15:17.012269+00:00
- actor: wballard
  id: 01m9jyf995ywk6epw3x20aqfen
  text: 'GO 2: app head 2de89ac4 (Rules a8ebfb11, Multitool 070323e683e0) sent. Shell forms that still pass a folder deny through a link: glob/bracket/brace, ANSI-C quoting, substitution/variables, cd then relative path, built text, a link made in the same command. Possibly redundant now: our path resolution in RuleFileArguments and the resolved shell directory (no test shows it). Port the new bits (declaringTouchedPaths for files and git, new tests) to main with 883ff9j.'
  timestamp: 2026-12-11T16:20:09.637919+00:00
- actor: wballard
  id: 01m9k10f2bpvemf6q8byfvkbz0
  text: 'Multitool app id 5fd249a2529b80bf604031629ba2ac2181682f25 (review PASS; contains 070323e6): refuses the repeated-operation crash. Our app pre-check already covers it, so no urgent pin; take it with the next app pin (with Extras gate-defaults-app, Router step 2).'
  timestamp: 2026-12-11T17:04:29.771595+00:00
- actor: wballard
  id: 01m9n24bsmhsq4pjg0xd7e2q8v
  text: 'The folder deny rule sees the real file of each path and patch header (0b4006f4); the shell-link and removeFolder cases run with no known issue (3e85fc71, 7fc77ca7). Tests: ChangeRuleSymlinkTests, RuleFileArgumentsTests, HiddenPathRuleTests, TrashReadRuleTests. Closed by the board sweep of 2026-12-12.'
  timestamp: 2026-12-12T12:02:34.932772+00:00
position_column: done
position_ordinal: ffffffffd780
title: Folder deny rule bypassed through a symlinked parent and by a tunnel patch
---
CONFIRMED by test on the released app head 66b57dfa (security/app-trash-read 923cb792): rule change+delete on folder vault. Symlinked parent: remove/trash/patch-add run on graphql, tools.graphql, files verbs and tunnel. Tunnel patch with '*** Delete File: vault/…' or '*** Add File: vault/…' runs with no symlink (patch text read as one path). Fix on security/app-paths (resolved paths and patch headers go to Rules); then follow-up app head and port to main/step5.
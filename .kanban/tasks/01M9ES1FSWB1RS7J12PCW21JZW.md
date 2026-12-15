---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9et1cvxznak3qbhezd0w435
  text: 'Multitool main c49e254d: `withFiles(..., deniedPaths: FilesDeniedPaths, folderWatch:)` REQUIRED (`.none` or `FilesDeniedPaths(Set<URL>)`); every files verb and the files group refuse a denied path and all under a denied folder with PATH_DENIED (symlinks, `..`, case resolved; list/tree omit it; grep/glob skip and list it once with reason `denied`; diffs and the change feed give nothing; a folder holding it cannot be removed or trashed). Our lines: ToolCatalog.swift:752 (pass the record file + the home secrets folder; maybe also the agent''s config/home folders if the user decides so), Tests PromptContentTests.swift:44 (`.none`), doc comments ToolCatalog.swift:697 and ToolSectionCodec.swift:92. NOT covered: tools.shell, a runCode command, and the GIT capability (its guard gets `.none`): a git op in a repo that contains the home (e.g. a dotfiles repo at ~) can still read/write/delete the record. Do at the move (pin Multitool ≥ c49e254d) after hotfix 3 merges.'
  timestamp: 2026-12-10T01:45:42.525139+00:00
- actor: claude-code
  id: 01m9et2aymnxrx42jks7pr3xz8
  text: 'Multitool card ^n6fen6w (in work): `withGit(..., deniedPaths:)` REQUIRED, same FilesDeniedPaths; each git op that writes the work tree or the index (checkout/restore incl. `.` and a branch switch, rm, add, mv, stash, reset --hard, clean, merge/rebase/cherry-pick/revert, apply) is refused with PATH_DENIED when it touches a denied path; reads give no content. Our withGit site passes the same denied set. Id and line follow from Multitool.'
  timestamp: 2026-12-10T01:46:13.332686+00:00
- actor: claude-code
  id: 01m9ewbpzqvc2nwvfz1rzhr04s
  text: 'From the hotfix 3 round-3 review (low, needs file access): after a hand edit removes recorded server A and gives `mcp.A.header.X` to server B with an attacker url, a later person change of B in the app (e.g. toggling enabled because B does not connect) moves A''s item into `mcp.B.*` (one holder that held it before; SettingsMCPServerStorage.swift:136-142 with requireMovableItems ~205-222) and ofPersonWrite records B at the attacker url. Possible fix: move an item only when the save''s change of that server is a RENAME (hasSamePlace match to a removed server), not on any change. Closes with the files/config denial of this card.'
  timestamp: 2026-12-10T02:26:17.719023+00:00
- actor: claude-code
  id: 01m9fv8nwbzxdsxzfyqd3gxyxs
  text: 'TRIAGE 2026-12-10: BLOCKED ON the user''s decision whether the files tool and the git tool also deny the agent''s own config.yaml and home folders. The secrets-folder part is DONE ON watcher/one (not main): c0b2ffc0 passes the secrets folder to withFiles(deniedPaths:) and withGit(deniedPaths:). The round-3 item (move a Keychain item only on a rename, SettingsMCPServerStorage.swift:124) is not done; its fix is known, and it closes with this decision.'
  timestamp: 2026-12-10T11:26:24.139174+00:00
- actor: wballard
  id: 01m9n42mbjagad8axsxc85qcxv
  text: 'Obsolete: user decision 2026-12-12 (no path or folder protection, no redundant security; the OS sandbox protects files; rule event per call).'
  timestamp: 2026-12-12T12:36:35.314586+00:00
- actor: wballard
  id: 01m9n552nb6gb4hcp74vvprey5
  text: 'obsolete: user decision 2026-12-12, no path protection. Removed on main a9f7da48 (deniedPaths passed as .none, no config.yaml/agent-home protection).'
  timestamp: 2026-12-12T12:55:24.075494+00:00
position_column: done
position_ordinal: ffffffffff9680
title: The files tool of a session in ~ can reach the user config.yaml and the secret address record
---
#security design question (coordinator, 2026-12-09). From a session whose folder contains the user's home (e.g. a session in `~`), the model's files tool can read/write the user `config.yaml` (XDG config) and the agent's local home (`$XDG_DATA_HOME/acp-agent`, incl. `secrets/addresses.json` and the first-record mark). A model may change config through settings anyway (D100 (a)), and the address record (^m9df7c5) protects the secrets; the record and its mark are covered once Multitool's `withFiles(deniedPaths:)` (^qnrdaay) lands (pass the secrets folder). Open question for the user: should the files tool also deny the agent's own configuration and home folders (config.yaml edits then only through settings, with the rule gate and notices)?
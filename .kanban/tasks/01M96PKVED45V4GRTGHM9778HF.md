---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m96w64cadpfnwhd7vj3f23p6
  text: |-
    ### implement — changed, the full test is open
    - Commit: 223c0609 on the local branch `import-marketplaces` (not pushed).
    - The gap: with the check off, a real child run changed the list with `tools.settings.querySettings` in `runCode`. With the check on, the same test gives `CHILD_RUN`, and the list does not change.
    - The correction: the `SettingsStore` compares the list of the level before and after the change, in the same actor call as the write. Thus the refusal is for the new key, the old key, the parents `tools` and `tools.skills`, a set and a clear, and the USER and the SESSION level. A child run can still read the list, and can write `tools` with the same list.
    - The other ways: the `settings` tool and the `settings` endpoint use the one `SettingsEngine`, so the check is for both. The `marketplaces` tool and the registry have their own refusal. A child run with the `files` or the `shell` tool can write a `config.yaml` as each other file, if the rules of these tools permit it. I did not change that.
    - The full test is OPEN. It had 3303 tests and 3 failures in `MCPCompositionTests` (`connectFailed` from the real test server), at a load of about 95. Another task corrects the cause.
    - Next step: rebase on the correction of the MCP tests, and run one full test.
  timestamp: 2026-12-06T23:49:19.370158+00:00
position_column: doing
position_ordinal: 8a80
title: A child run cannot change the marketplace list through the `settings` tool
---
## What
Found during ^jwb3qxw (2026-12-06), by reading the code. A child agent run cannot change the marketplaces with the `marketplaces` tool (`CHILD_RUN`, D193). But it can change the same list with the general `settings` tool, because `SettingsEngine` refuses only a change of the profile in a child run. This is not new with ^jwb3qxw.

Do this after ^cmwz24j, because that card adds the new key path `tools.marketplaces`.

## Work
- [x] First write a test that shows the gap: a child run changes the list with the `settings` tool.
- [x] `SettingsEngine` refuses the change from a child run for the new key path `tools.marketplaces` and for the old one `tools.skills.marketplaces`.
- [x] It also refuses a write of a parent of these keys (`tools`, `tools.skills`) and a remove or a reset, if the write changes the list.
- [x] Look for the other ways of a child run to change the list, for example the `settings` endpoint. Write the result on this card.
- [x] A read stays possible, and a change by the user or by the root agent stays possible.
- [ ] Tests and docs. The full `swift test` is green. #bug
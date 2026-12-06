---
assignees:
- claude-code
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
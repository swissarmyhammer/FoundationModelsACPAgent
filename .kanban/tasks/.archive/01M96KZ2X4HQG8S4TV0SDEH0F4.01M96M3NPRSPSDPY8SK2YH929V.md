---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m96m3getjpaka2gt6h1yxkmr
  text: 'Closed with no change. The coordinator withdrew the proposal (message of 2026-12-06): a project list stays, with the behavior of today, and there is no diagnostic for it. The contract says this in the section "The scope of the marketplaces" (TestudoApp 97641ac9).'
  timestamp: 2026-12-06T21:28:04.826930+00:00
position_column: todo
position_ordinal: 8d80
title: A project `config.yaml` adds no marketplace
---
## Waits for
The answer of the user. The code of today reads a project list on purpose, so this is a change of behavior. Do not start before the answer.

## Why
Proposal of the TestudoApp coordinator (swissarmyhammer-92, 2026-12-06). A marketplace is a source of code and instructions. A project folder can be a cloned repository, so it must not add a marketplace silently. Each `marketplaceId` must name an item of the one list of the server.

## The behavior today (7d5ea39b)
A list in a project `config.yaml` REPLACES the list of the server in that folder, because the merge replaces an array as a whole. The agent then installs from it:
- `Tools/ToolCatalog.swift:1030`, `startSkillsMarketplaces`: the store of each session (skills and agents).
- `Agent/SessionSetup.swift:1211`, `marketplaceMount(workingDirectory:)`: the list after a change of the registry.
- `ComposedAgent.swift:284`: the clone and the update at launch.
- `Configuration/ProfileStore.swift:359`: the profiles.
A project can also turn all marketplaces off with `marketplaces: []`.

## Change, if the user agrees
- [ ] A marketplace list in a project `config.yaml` (the new key and the old key) changes nothing in the list that the agent uses.
- [ ] The host gives a diagnostic for it: `WARNING`, with the path of the file. The text tells the user to add the marketplace to the server setting. Ask the coordinator for the code of the diagnostic.
- [ ] Tests: a project list installs nothing at launch and in a session, and each `marketplaceId` is in the list of the server.
- [ ] README and ARCHITECTURE.md.

^jwb3qxw uses one store for the host, so it makes the same change for skills and agents. It must not be pushed before the answer.

#tool-consistency
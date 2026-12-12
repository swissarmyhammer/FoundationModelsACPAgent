---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m989x4ahj48z3y6wxv8esth3
  text: |-
    The design is accepted (coordinator, 2026-12-07). The user ordered that the choice is not hardcoded: "make sure the method we include certain tools in the system prompt rather than via search is not just hardcoded slop". This replaces the work list above where they differ.
    - Each catalog tool is ALWAYS in the Multitool registry (also `sessions`, which is not there today because `withSessions` is never called), so `searchTools` and `runCode` reach each one.
    - One setting `tools.direct`, default `[sessions, agents, skills]` in `builtin.config.yaml`, read through the normal levels (a list: a higher level replaces it whole). The `settings` tool and endpoint show and change it. The surface mounts the same instance at the top level for each name in it, after the filters of the agent definition. `searchTools` and `runCode` are always direct and are not in the list.
    - (b) A tool has NO default of its own. A new tool is in code mode until a person adds its name.
    - (a) The set of an agent run becomes data too: a second key (for example `tools.directForRuns`) whose default is EXACTLY the set of today (`AgentsComposition.swift:381-408`: `marketplaces`, `skills`, and `agents` only when `tools:` names it). The security limits of a child run (no `sessions`, `models`, `mcpServers`, `rules`) stay code: such a tool is refused by its trust rule whatever the setting says, with a doctor finding when the setting names it. Write on this card where that rule is.
    - An unknown name, or a tool with no input, gives a load warning and a doctor finding. The doctor shows the direct tools of a new session and the token count of each one.
    - The built-in skill `sessions/SKILL.md` of Multitool says "`tools.sessions` in `runCode`". It becomes true with this card: tell the coordinator when it is on `main`.
    - The hardcoded list `endpointToolNames` (`ToolCatalog.swift:355-367`) gets its own card.
    - Tests: a change of the setting changes only a NEW session; a test tool of a session factory becomes direct by its name in the setting with no code change; the plain queries find the four tools; the token numbers before and after go to the coordinator.
    - No code before steps 1 to 3 are done.
  timestamp: 2026-12-07T13:08:18.897109+00:00
- actor: claude-code
  id: 01m9fvb8fytewqgh24hq43jkt8
  text: 'TRIAGE 2026-12-10: STALE — superseded by the decision of the user of 2026-12-08 (TestudoApp `features/catalog-contract.md`, "Direction, decided by the user on 2026-12-08", lines 9-23): ONE mount, each operation is a direct tool AND a `runCode` function AND a `searchTools` entry; no host selects a different way. A `tools.direct` setting with a chosen direct set conflicts with that. The new work is ^xbwvetq (the tool surface of 2026-12-08) and ^3q2q8t8 (one tool mount, three doors). Nothing of this card is on main (no `tools.direct`).'
  timestamp: 2026-12-10T11:27:48.734893+00:00
position_column: done
position_ordinal: ffffffffc280
title: A session gets `sessions`, `agents` and `skills` directly, and the other catalog tools through `runCode`
---
## Why
Decision of the user (2026-12-07, through the coordinator). A session gets `sessions`, `agents` and `skills` as direct tools. `rules`, `marketplaces`, `mcpServers` and `models` are NOT direct tools any more. A model finds them with `searchTools` and calls them through `runCode`, where they stay complete. The reason: about 7,100 tokens of schema in each prompt today, and about 1,000 more with the one-line descriptions of the write operations.

## When
After step 3 (^zjbkcwk), or with it.

## Facts (a search at 1310adb9)
- The tools are mounted in `Tools/ToolCatalog.swift` (for example `mcpServersToolName` at line 633, `makeSessionsTool` at line 656, the top-level `rules` tool at line 352).
- This repository has no built-in skill file and no agent definition file in Sources. Only `Resources/builtin.config.yaml`. The built-in skills and the instructions come from other packages: check them for a direct call of the four tools, and send the result to the coordinator.

## Work
- [ ] Measure the tokens of the tool schemas of a new session BEFORE the change, with the model of the default profile. Write the number here.
- [ ] Mount only `sessions`, `agents` and `skills` (and the tools that are not catalog tools, as today) directly. The four tools stay in the catalog of `searchTools` and `runCode`, with each operation.
- [ ] A test for each of the four: `searchTools` with a plain query finds the tool ("add an mcp server", "which model", "add a rule", "add a marketplace"), and an operation of it runs through `runCode`.
- [ ] A child run keeps its present limits on these tools (the marketplace list, the profile): test it through `runCode`.
- [ ] The system prompt, the built-in skills and the child agent definitions do not name a direct call of the four. Search our package and the packages that give them.
- [ ] Measure AFTER, and send the two numbers to the coordinator.
- [ ] README and ARCHITECTURE.md.
- [ ] The full `swift test` is green.
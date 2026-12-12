# FoundationModelsACPAgent

[![CI](https://github.com/swissarmyhammer/FoundationModelsACPAgent/actions/workflows/ci.yml/badge.svg)](https://github.com/swissarmyhammer/FoundationModelsACPAgent/actions/workflows/ci.yml)

A complete [Agent Client Protocol](https://agentclientprotocol.com) coding
agent over local models — one type to construct, one connection to serve.

`RoutedACPAgent` composes the family: Router resolves the models, a layered
dotfolder stack gives configuration, instructions and skills, and a code-mode
tool surface gives the model files, shell and MCP behind one `runCode`
function. A frontend chooses a dotfolder name. Everything else derives.

```swift
import Foundation
import FoundationModelsACP
import FoundationModelsACPAgent

// The one choice a frontend makes. It roots <cwd>/.acp-agent/ for the
// project layer and the transcripts.
let name = try DotfolderName("acp-agent")
let cwd = URL(
    fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)

// The home of the host: here the XDG folders, ~/.config/acp-agent/ for the
// user layer. An app gives its own two roots and its projects folder with
// AgentHome.makeCustom.
let home = AgentHome.makeXDG(name: name, environment: ProcessInfo.processInfo.environment)

// Loads the configuration stack and resolves the profile over the real
// models: the configured weights download on first use and stay resident.
let composed = try await ComposedAgent.compose(name: name, workingDirectory: cwd, home: home)

// Full duplex on one pipe: the read loop serves every request while a prompt
// streams session/update notifications. stdout carries ndJSON only; logs go
// to stderr. A read-one-then-write-one loop deadlocks here.
let connection = await composed.serve(over: .stdio, logger: .standardError)
// The connection serves until the client closes the wire. A closed connection
// frees its sessions and they go on, so the host closes each open session
// before it exits, and the history of each session is written.
_ = await connection.closed
await composed.waitForConnectionTeardown()
await composed.closeOpenSessions()
```

A host that makes its own `AgentSideConnection`, for example over an
in-process transport, gives the agent from the factory closure. The call is
synchronous and does not throw, and it starts no transport of its own:

```swift
// No time limit: a request of the agent to the client waits for a person.
let connection = await AgentSideConnection(stream: transport, requestTimeLimit: .noLimit) { connection in
    composed.agent(boundTo: connection)
}
```

A host app calls `ProcessDescriptorLimit.adjustForAgent()` one time at its start. It makes
the call before it makes the agent. The `acp-agent` CLI makes the same call. The call sets the
soft open file limit of the process to the lower of the hard limit and `OPEN_MAX`. It raises a
lower limit, and it lowers a higher limit. It logs the limit before and after the change.

The same composition, with its full commentary, is
[`Sources/FoundationModelsACPAgent/ComposedAgent.swift`](Sources/FoundationModelsACPAgent/ComposedAgent.swift),
the composition the `acp-agent` CLI builds every mode on.

## Install

```swift
.package(url: "https://github.com/swissarmyhammer/FoundationModelsACPAgent.git", branch: "main")
```

## The machine, and the models

A profile fills four model slots at one time, and Router's `JointFit` prices
the four models together against the memory of the machine. The agent also
needs a context window of 32K tokens or more: the minimum window. The agent
computes the fit of each profile for this Mac: `acp-agent profiles` and the
`models` endpoint show it (`fit`, `requiredBytes`, `budgetBytes`, `fitError`),
and `acp-agent doctor` shows the fit of the selected profile. No document
states a memory figure for a profile.

| Slot | Model | MTP drafter |
|---|---|---|
| `standard` | the `standard` list of the profile file: a profile file must name it | the `drafter` of the item |
| `flash` | the `flash` list of the profile file, or else its `standard` list | the `drafter` of the item |
| `embedding` | `erjigit17/embeddinggemma-300m-ane-coreml` | none |
| `decision` | `h2oai/h2o-lightning-4b-gguf/h2o-lightning-4b-Q4_K_M.gguf@61f8d8b7a8c2d84426d0d143ca187f65d235934b` | none |

The `embedding` and `decision` rows are the defaults of a profile file that
leaves out those keys.

The model configuration is by profile. A profile is a file,
`profiles/<name>.yaml`, and `profile: <name>` in `config.yaml` selects one.
The agent has no compiled profile. The default profiles are files in the
`profiles` folder of the skills marketplace (the
[swissarmyhammer/skills](https://github.com/swissarmyhammer/skills) repository,
the default of `tools.marketplaces`). The `MARKETPLACE.md` of the marketplace
states them in its `defaultProfiles` list, from the largest to the smallest,
for example `defaultProfiles: [large, medium, small]`. The agent reads this
list from the default marketplace only, the first marketplace of the list
that the host ships, and not from an other marketplace of the list. The
profile files of the marketplace name the models of each one.

When no layer sets `profile`, the agent uses the first default profile, in the
order of the marketplace (`defaultOrder` of the `models` endpoint), that fits
the Mac with the minimum window. When the agent cannot read a fit (there is no
Metal device, or the estimate fails or is cancelled), it uses the last default
profile of the list. When the marketplace states no default profile (before
the first clone of the marketplace, when that clone failed, with an empty
`tools.marketplaces`, when the default marketplace is off or not in the list,
or with a `MARKETPLACE.md` with no `defaultProfiles` list), the agent has no profile: the load gives a warning, and the agent does
not start until the clone is there or you select a profile. Each session and
the `acp-agent` commands `run`, `acp`, `config show` and `doctor` use the same
choice. To select a profile yourself, set `profile`:

```yaml
profile: <name>
```

`acp-agent profiles list` gives the names.

### Profile files

A profile file is in the `profiles` folder of a layer: the project layer
`<cwd>/.<name>/profiles/`, then the user layer, then the marketplace layer.
The marketplace layer is the `profiles` folder at the root of each marketplace
of the merged `tools.marketplaces` list; a later marketplace of the
list wins over an earlier one. The first layer that has a name wins, as a
whole file: the layers do not merge. A user or project file of the name
`large` overrides the marketplace `large`, and a delete of that file brings
the marketplace one back. The marketplace profiles are read-only.

A git marketplace is a clone in the skills marketplace cache, the same clone
that the skills of each session read. A local folder marketplace (a `file://`
URL with no `.git`) is read directly. Its profiles are in `<folder>/profiles`,
beside its `skills` folder, or in `<folder>/<path>/profiles` when the source
has a `path`. Its agents are in the `agents` folder beside `profiles`, with
their partials in `_partials`. The `MARKETPLACE.md` of a marketplace is beside its `profiles`
folder, and the `marketplaces` endpoint gives its `description`. The first launch has no clone, thus no
profile. Thus each launch syncs the marketplaces before it reads the profiles:
first the work on the disk, with no network (a snapshot that waits for the
launch, and a snapshot that an older version wrote), then the sync of each git
marketplace to its remote head. The launch waits for the sync and shows the
progress: the `acp-agent` CLI writes `Syncing marketplaces: <ids>` and each step
to stderr. A host app can let a person skip the wait
(`MarketplaceLaunchSync.skip()`): the launch then uses the installed snapshots,
the sync continues in the background, and the doctor of the host tells of the
skip. The CLI has no skip: a headless launch waits until each server answers or
its connection fails. An error of the sync does not stop the launch: the log
tells it, and the launch reads the profiles that the disk has. To launch with
no install of a new commit, set `SKILLS_MARKETPLACE_AUTOUPDATE=0`: the launch then
only checks the remotes. `acp-agent config show` and
`acp-agent doctor` make no clone. When no layer has the selected profile or the fallback profile
(for example with no network on the first launch, or with
`marketplaces: []`), the load gives a warning, `doctor` shows it, and the agent
does not start: save a profile file to the user layer, or list a marketplace
that has a `profiles` folder.

A marketplace profile has the key `requires`: the lowest version of the agent
that can load the profile, a quoted version string such as `requires: "0.1.0"`.
The compare is a semantic version compare with the version that the agent
reports in `initialize` (`RoutedACPAgent.buildVersion`). The agent does not list
a profile whose `requires` is higher than its version, and a lower layer with
the name applies. The `models` endpoint gives a finding for each such file
(`diagnostics`, with the code `REQUIRES_NEWER_VERSION`). A file of any layer can have the key.

A file is Router's `ProfileDefinition` in YAML. The name of the file is the
name of the profile:

```yaml
# ~/.config/acp-agent/profiles/coder.yaml
description: Qwen3 4B, for a quick test.
standard:
  - mlx-community/Qwen3-4B-4bit
flash:
  - mlx-community/Qwen3-4B-4bit
```

The keys are `description`, `standard`, `flash`, `embedding`, `decision`,
`context`, `decisionContext`, `kvBits`, `cluster` and `requires`. `standard`
is required: the agent has no compiled profile and Router has no default
standard model, so a file with no `standard` key is an error that names the
file ("the profile file <path> names no standard model: add a "standard" list
of models to it, because the agent has no default standard model"). Each other
key is optional.
`cluster: off` keeps the models of the profile on this Mac, whatever the
`cluster` section of `config.yaml` says. A key that the
file leaves out takes the default of Router's `ProfileDefinition` — not a key
of another profile (a default profile included), not of the selected profile,
and not of another layer:

| Key | Default |
|---|---|
| `description` | an empty text |
| `standard` | none: the file must name it |
| `flash` | the `standard` list of the same file |
| `embedding` | `erjigit17/embeddinggemma-300m-ane-coreml` (`defaultEmbeddingCandidates`) |
| `decision` | the `h2o-lightning-4b` GGUF (`defaultDecisionCandidates`) |
| `context` | none: the context comes from the model |
| `decisionContext` | 16384 tokens (`defaultDecisionContext`) |
| `kvBits` | none: an unquantized KV cache |

Thus a file with only `standard` uses that model in the `flash` slot too. Each
default profile file names its `standard` models and only the other keys that
differ from the defaults. A slot is a
list of models, each a string `owner/name[/path][@revision]` or a mapping
`{repo, drafter}`. `kvBits` quantizes the KV cache of each language model of
the profile: `8` or `4`, and no key for an unquantized cache; any other value is
an error. `context` overrides the working context in tokens; a file
should usually leave it out, because the context comes from the model. A
`name` key must be the name of the file. An unknown key, or a value that does
not decode, is an error that names the file and the key.

`profile` names a profile of any layer. A name that no layer has does not
stop the agent. The load gives a warning that names the value and every
available name, and the agent uses the profile that it uses when no layer
sets `profile`: the first default profile that fits. The agent
writes the warning to its log, `acp-agent config show` writes it to stderr,
and `acp-agent doctor` shows it. A write of a name that no layer has through
the `settings` tool or the `settings` GraphQL endpoint is refused, and the
error lists every available name. An old `config.yaml` with the map form of
`profile` loads: `preset` gives the name, and each other key (`name`,
`description`, `standard`, `flash`, `embedding`, `decision`,
`decisionContext`, `kvBits`) gives a warning and is ignored.

A change of a profile, or of the selected profile, applies at the next launch
of the agent. `acp-agent profiles` lists, shows, saves and deletes the
profile files. The `models` tool and the `models` GraphQL endpoint list each
profile with its layer, its fit, the memory that it needs (`requiredBytes`,
also when it does not fit: then the smallest budget from which it fits; null
when the estimate cannot compute it, and `unknownNeedReason` then says why:
`MODEL_NOT_SIZED`, `NO_CANDIDATE`, `CANCELLED` or `ROUTER_UNAVAILABLE`), the
context window of that need (`contextTokens`) and its place in the default list
of the marketplace
(`defaultOrder`, 0 for the first, null when the profile is not a default
profile), give the id of the marketplace of the profile (`marketplaceId`, null
for a profile file of the user or the project), give a finding for each profile
file that does not load (`diagnostics`), and change a profile file; the
`settings` tool selects one with the key path `["profile"]`. A child agent run
and an external client cannot change a profile.

The `models` tool has these operations. It takes no GraphQL document.

| Operation | Other verbs | Parameters | Answer |
|---|---|---|---|
| `list profiles` | `all` | none | Each profile. |
| `show profile` | `get` | `id` | One profile with its `path`, `content`, `models`, fit, reasoning effort levels and `diagnostics`. With no `id`, the list. |
| `add profile` | `create`, `new` | `id`, `layer`, the keys of the file, `content` | The new profile. |
| `edit profile` | `update`, `change` | `id`, `layer`, the keys of the file, `content` | The changed profile. |
| `remove profile` | `delete`, `rm`, `del` | `id`, `layer` | `id`, `layer`, and the `profile` that applies after it. |
| `list models` | `all` | none | The model of each slot of the selected profile. |
| `list diagnostics` | `all` | none | One finding for each profile file that does not load. |

The keys of the file are `description`, `standard`, `flash`, `embedding`,
`decision`, `context`, `decisionContext`, `kvBits`, `cluster` and `requires`. A
model of a slot is the text of its reference, or the JSON text of an object for a
model with a drafter: `{"repo": "owner/name", "drafter": "owner/name"}`. `layer`
is `user` or `project` in lower case. The tool also accepts the upper case, and
`everywhere` for `user`. The project layer is the folder of the session: the tool
has no `cwd`. The tool has the rules, the codes and the parameter names of the
endpoint below. A refused change gives the code and the message of the error. A
field with no value is absent from an answer.

The catalog fields of the `models` endpoint:

| Field | Other names | Effect |
|---|---|---|
| `profiles(cwd:)` | `listProfiles`, `allProfiles`, `modelProfiles`, `presets` | Each profile. |
| `profile(id:cwd:)` | `getProfile`, `showProfile` | One profile, or null. |
| `diagnostics(cwd:)` | `listDiagnostics` | One finding for each profile file that does not load. |
| `models` | `listModels`, `allModels`, `slots` | The model of each slot of the selected profile. |
| `cursor` | none | The cursor of the newest change, for `changes(after:)`. |
| `addProfile(input:)` | `createProfile` | Writes a new file. `PROFILE_EXISTS` when the layer has the id. |
| `updateProfile(input:)` | `editProfile` | Changes the given keys of a file. Each other key stays. |
| `removeProfile(input:)` | `deleteProfile` | Removes a file. Gives `id`, `layer` and the `profile` that applies after it, or null. |
| `changes(after:)` | `profileChanges`, `profilesChanges`, `modelChanges`, `modelsChanges`; `since` for `after` | Each change after the cursor. `RESYNC_REQUIRED` ends it when a change after the cursor is lost: start again with the `cursor` query, then read the profiles. |

A profile has `id`, `name`, `description`, `layer { name root }`,
`marketplaceId`, `path` and `content`, `diagnostics`, and the fields of its
models, its fit and its selection. `content` is
the full YAML text of the file that `path` names, in each layer. The endpoint
reads that text only for a query that selects `content`. `marketplaceId` is the
`id` of the marketplace in the marketplace list: its alias, or else its
repository name.

The input of an add and of an update has `id`, `layer`, `cwd` for `PROJECT`, and
the keys of the profile file, or `content` for the full text of the file. An add
with no `layer` writes `USER`. An update or a remove with no `layer` changes the
first of `PROJECT` (with `cwd`) and `USER` that has a file of the profile.

A finding is the shared type `Diagnostic` of FoundationModelsExtras: `code`,
`severity`, `id`, `path` and `message`. The severity is `ERROR`, because the file
does not load. `diagnostics(cwd:)` gives the findings of each layer, and
`diagnostics` of a profile gives the findings of its id in each layer.

| Code of a finding | Cause |
|---|---|
| `FAILED_READ` | The file cannot be read as UTF-8 text. |
| `UNKNOWN_KEY` | The file has a key that a profile does not have. The message names the key. |
| `MISMATCHED_NAME` | The `name` value is not the name of the file. The message has the two names. |
| `DECODE_FAILURE` | The text does not decode as a profile for an other cause. |
| `REQUIRES_NEWER_VERSION` | The `requires` value is higher than the agent version. |

A file with more than one fault gives one finding, for the first fault that stops
the load: an unknown key, then a wrong name, then a wrong value.

The older field `profileNotes(cwd:)` stays, with its own type `ProfileNote`. It
gives only the files that need a higher agent version. Each of its notes is also
in `diagnostics`.

A refused change has one of these codes in `extensions.code`:

| Code of an error | Cause |
|---|---|
| `NOT_FOUND` | No layer, or not the layer of the call, has a file of the id. |
| `PROFILE_EXISTS` | An add of an id that the layer has. |
| `PROFILE_READ_ONLY` | A change of `MARKETPLACE`, or of an id that only `MARKETPLACE` has. |
| `INVALID_PROFILE` | The profile does not decode, or the id is not a plain file name. |
| `EXTERNAL_CLIENT_READ_ONLY` | An external client sent the change. |
| `CHILD_RUN` | A child agent run sent the change. |
| `MISSING_CWD` | A change of `PROJECT` has no `cwd`. |
| `INVALID_CWD` | `cwd` is not an absolute path. |
| `NO_LEVEL` | The settings folders give no folder for the layer. |

`id` is also `name`, `profileName`, `profileId` or `profileID`; `layer` is also `source` or
`target`; `content` is also `text`. The older field `saveProfile` (adds or
replaces) stays with its own arguments.

**Version 2 of the `models` schema breaks one selection, one mutation and three error codes.**
`layer` of a profile
is now the object `ProfileLayer { name root }`, and not an enum value. Change the
old selection `{ layer }` to `{ layer { name } }`. `root` is the folder that
holds the `profiles` folder of the layer, or null. The enum has the new name
`ProfileLayerName` and the same values: `PROJECT`, `USER` and `MARKETPLACE`. The
`layer` of each input, of `saveProfile`, of a profile note
and of the payload of `removeProfile` is still an enum value. A document that
declares a variable of the type `ProfileLayer` must use `ProfileLayerName`.

`deleteProfile` is now an alias of `removeProfile`. It has the same `input` and
the same payload. Change the old call `deleteProfile(name: "custom", layer: USER)`
to `deleteProfile(input: {id: "custom", layer: USER}) { id }`.

Version 2 replaces these error codes of the profile mutations. Each other code
stays.

| Old code | New code |
|---|---|
| `READ_ONLY` | `PROFILE_READ_ONLY` |
| `INVALID_NAME` | `INVALID_PROFILE` |
| `NO_PROFILE_FILE` | `NOT_FOUND`, or `PROFILE_READ_ONLY` when only `MARKETPLACE` has the id |

The `decision` model is Router's `ProfileDefinition.defaultDecisionCandidates`:
one GGUF file of a Hub repository, at a pinned revision, which loads with
llama.cpp. It runs at a context of its own, Router's
`ProfileDefinition.defaultDecisionContext` (16384 tokens). The `embedding`
model is a Core ML model, which runs on the Apple Neural Engine.

The `standard` model of `large` decodes with MTP (multi-token prediction):
its MTP head drafts a few tokens each round, and the model checks them in one
pass. The output is the output of plain decoding, and it comes faster.

The first run downloads the weights of each slot, which is many gigabytes.
The weights stay in the Hugging Face cache, so a later run starts from
disk. `acp-agent doctor` is the command that checks a configuration before
the first run. It checks the configuration, the addresses of the secrets, the
home, the marketplaces, the profile (its download against the memory and the
free disk), the transcripts, the runtime, the cluster, the rule watches, the
GraphQL groups, the kanban board of the working folder and the machine id of
this Mac. It exits 0 when each check passed, 1 when a check failed, and 5 when
checks warned and none failed.

## Command line

`acp-agent` is one binary with one subcommand tree. `run` is the default
subcommand, so `acp-agent "write a haiku"` runs a prompt.

| Command | What it does |
|---|---|
| `acp-agent run` | Run one prompt, and print the answer. This is the default. |
| `acp-agent acp` | Serve ACP on stdin and stdout. |
| `acp-agent config show` | Print the merged configuration, and where each value came from. |
| `acp-agent config init` | Write a `config.yaml` with every key at its default, except `profile`: the file sets no profile, so the agent uses the largest profile that fits the Mac. |
| `acp-agent config path` | Print each layer path, and say which ones exist. |
| `acp-agent config edit` | Open the nearest `config.yaml` in `$EDITOR`. |
| `acp-agent instructions eject` | Write `Instructions.md` into a layer. |
| `acp-agent doctor` | Check that this configuration will actually work. |
| `acp-agent profiles list` | List each profile with its layer (`project`, `user` or `marketplace`) and the path of its file. A file that does not decode goes to stderr. `--json` gives the same data as one JSON array. |
| `acp-agent profiles show <name>` | Print the profile of a name as the text of a profile file, with each key that the file leaves out at the default of Router. |
| `acp-agent profiles save <name> <file>` | Check a profile file and save it to the user layer, or to the project layer with `--project`. |
| `acp-agent profiles delete <name>` | Delete the profile file of a name from the user layer, or from the project layer with `--project`. |
| `acp-agent snapshots list` | List each snapshot folder, with its checkpoint count, the time of its last checkpoint, and `recorded` or `unrecorded`. `--json` gives the same data as one JSON array. |
| `acp-agent snapshots remove <key>...` | Remove the snapshot folders of the named session keys. A key with no snapshot folder goes to stderr, and the exit status is 1. `--unrecorded` removes each folder that no recorded session has. |

`acp-agent --help`, and `--help` on any command, gives the options. Each
command that reads the settings takes `--home <dir>`, the folder of the home
of the CLI (see [The home](#the-home)).

## Tools

The model-facing surface is two code-mode tools from
`FoundationModelsMultitool` — `searchTools` and `runCode` — plus the
standalone `skills` and `agents` tools. A `runCode` run that does not settle
in its inline grace continues in the background. When the run settles, its
result is injected into the session as a new message, and that message starts
the model working again. While the run continues, the model does other work
that does not need the result, or it does nothing. The model does not call a
tool to wait for the result or to check it. Capability modules mount
inside the Multitool registry, one row here per capability. Each capability
is on by default. Set its config section to `false` to set it off. The `git`
and `kanban` groups have no switch: they are always on.

| Capability | What it gives the model | Config section |
|---|---|---|
| `files` | The `tools.files.*` verbs, confined to the session root set | `tools.files` |
| `shell` | The `tools.shell.*` verbs, with no sandbox, in the session working directory | `tools.shell` |
| `mcp` | The verbs of each connected MCP server, as `tools.<server>.*` | `tools.mcp` |
| `codeContext` | The `tools.code.*` verbs of the `code` tool — `search`, `searchSymbols` and `detectProjects` — over an index of the session working directory. Each other operation (symbol lookup, call graph, blast radius, the language server operations) is a field of the GraphQL group `code` and of the `codeContext` GraphQL endpoint over the same index. The endpoint and the verbs are only in the `open` tool mode | `tools.codeContext` |
| `web` | The `tools.web.search` and `tools.web.read` verbs: search the web, and read one page | `tools.web` |
| `git` | The read-only GraphQL group `git` of the `graphql` tool — `blame`, `commits`, `commit`, `status`, `branches`, `changes` and `diff` — over the repository of the session working directory. It has no `tools.git` verb | none: always on |
| `environment` | The read-only GraphQL group `environment` of the `graphql` tool — `variables` (the environment variables of the agent process), `os` (the platform, the host and the user) and `now` (the date and the time). It has no `tools.environment` verb | `tools.environment` |
| `kanban` | The `kanban` group of the `graphql` tool: the task board of the session working directory, the same schema as the `kanban` endpoint. The tool has no verb of its own: each kanban operation is GraphQL only. Each session has its own actor, so `undoChange` of one session does not reverse the change of another session. The `acp-agent` executable has this tool. A host that composes the agent in its process gives `KanbanOperationTool.sessionToolFactory` of the product `FoundationModelsACPAgentKanban` to `ComposedAgent.compose(..., sessionToolFactories:)` | none: always on |
| `snapshots` | The `tools.snapshots.*` verbs — `take` and `rollback` — and the GraphQL group `snapshots`, which lists them, over the workspace snapshots of the session. Each tool call that changes a file of a git work tree makes one checkpoint. A rollback returns the work tree to a checkpoint and adds a new checkpoint, so the history is append only. The snapshots are in the `snapshot` folder of the hook data of the home: `<local>/hooks/snapshot` of a custom home, and `$XDG_DATA_HOME/<name>/hooks/snapshot` (default `~/.local/share/acp-agent/hooks/snapshot`) of the XDG home of the CLI. The folder of a session stays after the session ends, and the agent removes no folder at start, because another process can run the session of a folder. Empty Trash (`_sah/session/emptyTrash`) removes the folder of a deleted session when no other session of its working directory is left. `acp-agent snapshots list` shows the folders, and `acp-agent snapshots remove` removes the ones that you name, or each `unrecorded` one with `--unrecorded`. A folder is `recorded` when the recording root of a registered project has the session folder, with its `index.md`, of its session. Always on | none |
| `settings` | The `tools.settings.querySettings` verb: one GraphQL document over the agent settings, the same schema as the `settings` endpoint. A query gives the merged value of a key for the session folder and the level that set it. A mutation sets or clears a key on the `USER` level or on the `SESSION` level of the session folder. The verb takes no `cwd`: the session folder applies, and a `cwd` of a different folder is refused. It is only in the registry, not a top-level tool. Always on | none |
| `skills` | The standalone `skills` tool, over the `skills` dotfolder stack and the `marketplaces` list. Always on | none |
| `marketplaces` | The `marketplaces` group of the `graphql` tool and the `marketplaces` GraphQL endpoint of `FoundationModelsMarketplaces`, over the marketplace list of the folder of the session. A session has no `marketplaces` model tool. See [The marketplaces group](#the-marketplaces-group). An empty list sets the marketplaces off, and the group stays on | `tools.marketplaces` |
| `marketplacesTrash` | Not a tool: the Trash of the marketplace list of the level. `trash marketplace` moves a marketplace from `tools.marketplaces` to this list, `restore marketplace` puts it back, and `empty trash` removes it for good. A session reads no marketplace of the Trash | `tools.marketplacesTrash` |
| `marketplaceFetchTimeoutSeconds` | Not a tool: the time limit, in seconds, of one fetch of a marketplace. The default is 60, and there is no value that sets the limit off: the value is above 0 | `tools.marketplaceFetchTimeoutSeconds` |
| `mcpTrash` | Not a tool: the Trash of the MCP servers of the user level. `trash mcp server` moves a server from `tools.mcp` to this list, `restore mcp server` puts it back, and `empty trash` removes it for good. A session connects no server of the Trash. A secret of a server in the Trash is in the Keychain item of its trash ID (`mcp.trash.<trashID>.header.<name>`), so a new server with the same name does not read it | `tools.mcpTrash` |
| `ask` | The `ask` tool of `FoundationModelsMultitool`: ask the person a question and wait for the answer. The operations are `text`, `number`, `confirm`, `choose`, `choose many` and `form`. The model calls the standalone tool (`ask({ op: "confirm", message })`) or a verb in a snippet (`tools.ask.confirm({ message })`). Each answer is `{ action, content, reason }`. Only a session with a person has the tool. A headless session (a schedule firing, `acp-agent run`, or a client with no elicitation capability) does not have it. A skill reads `tools.ask.enabled` | none |
| `agents` | The standalone `agents` tool of `FoundationModelsAgents` — `start agent`, `check agent`, `cancel agent`, `send agent`, `search agents` and `send caller`, with each other operation on agents and schedules in the `graphql` tool — over the agent folders `<id>/AGENT.md` and `agents/<id>/AGENT.md` of the `agents` dotfolder stack. Always on | none |

The `skills` tool, the `marketplaces` group and the `agents` tool are always on. A config that sets
`tools.skills: false`, `tools.agents: false` or `tools.agents.enabled: false`
still loads: the loader gives a warning, and the tool stays on.

A skill and an agent body read two families of flags (card ^v49kqhc):

- `tools.<noun>.enabled` is `true` when the noun tool is in the list of the model. The nouns are
  `files`, `shell`, `skills`, `agents`, `sessions`, `code`, `web`, `snapshots`, `mcp` and `ask`.
  The `tools:` and `disallowedTools:` keys of a session agent can turn a noun off.
- `graphql.<group>.enabled` is `true` when the group is in the one schema of the session. The
  groups are `agents`, `code`, `environment`, `files`, `git`, `kanban`, `marketplaces`,
  `mcpServers`, `profiles`, `rules`, `schedules`, `sessions`, `settings`, `skills` and
  `snapshots`. The `code` group is not in the schema of a `sandboxed` session, and `files` and
  `environment` follow their `tools` section. The keys of a session agent do not change the
  schema.

A noun that is a tool and a group has both flags. The three doors `searchTools`, `runCode` and
`graphql` have no flag. There is no `tools.kanban.enabled`: use `graphql.kanban.enabled`.

`tools.files` has four keys. `readOnly`, `allowSymlinks` and `recordsChanges`
are flags, and each default is `false`. `exclude` is a list of patterns in
gitignore syntax. The search verbs (`files.search`, `files.list` and each other
verb that walks a tree) skip a path that a pattern matches, also when a call
sets `respectGitIgnore: false`. A read or a write of an explicit path does not
change. The default list is the dotfolder of the agent, `.<name>/`
(`.acp-agent/` for the CLI), which holds the transcripts, thus a search does
not give the model its own earlier output. `ConfigurationLoader` puts the
default in from the dotfolder name. A list replaces the default; add the
dotfolder to your list to keep it. `exclude: []` turns the exclusion off.
`config show` and `config init` show the list in effect.

```yaml
tools:
  files:
    exclude:
      - .acp-agent/
      - build/
```

`tools.codeContext` has two keys. `autoInstall` (default `true`) says whether a
language server that is not installed is installed automatically.
`semanticSearch` (default `true`) says whether the index embeds each chunk with
the `embedding` slot of the profile, which the `search` verb of the `code` tool ranks with.
That pass is long for a large repository, and it uses the same GPU as the
model; with `false`, the index calls no model, each other verb works, and
`search` answers with an error that says the embedding layer is off. The
first index pass runs after the session starts, thus `session/new` does not
wait for it.

`tools.web` searches with no setup. With no API key, the providers are the
keyless result pages of DuckDuckGo (`duckDuckGoHTML`), then Brave
(`braveHTML`). An API key adds its provider before them. The agent reads
the keys from its process environment, and from the `tools.web.apiKeys` map:

| `apiKeys` key | Environment variable | Provider |
|---|---|---|
| `brave` | `BRAVE_SEARCH_API_KEY` (or `BRAVE_API_KEY`) | `braveAPI` |
| `tavily` | `TAVILY_API_KEY` | `tavily` |
| `exa` | `EXA_API_KEY` | `exa` |
| `serper` | `SERPER_API_KEY` | `serper` |
| `kagi` | `KAGI_API_KEY` | `kagi` |
| `searxngURL` | `SEARXNG_URL` (a base URL, not a key) | `searxng` |

The order to try is the order of this table, then `duckDuckGoHTML`, then
`braveHTML`. The first provider that gives results wins. A key in
`config.yaml` wins over the environment variable of the same provider. An
empty value is not a key. Another `apiKeys` key is an error that names the
valid keys.

```yaml
tools:
  web:
    enabled: true
    apiKeys:
      tavily: keychain:tavily-api-key
```

A value `keychain:<name>` is a reference. The agent gets the key from the
Keychain item whose account is `<name>`: the login Keychain under the service
`acp-agent` for the CLI, or the store that a host gives. A reference with no
item gives one warning that names the key path and the reference, and the key
is not set. A lookup that fails, for example on a locked Keychain, gives one
warning that says the lookup failed, and the key is not set. Another value is
the key itself.

Set `enabled: false` (or `web: false`) to set the web tool off. No key value
shows: `config show`, `/config` and the logs show
`keychain:<name>`, `<redacted>` or the provider name only, and
`/config export` writes the references and no key. `config show`
ends with one comment line that names the providers in force. The web verbs
run in the agent process, not as shell commands; they refuse private and
local addresses.

The `git` and `kanban` groups are always on, as the `skills` and `agents`
tools are: the rules gate each change. The git verbs only read the repository:
they change no file, no index and no branch. Their root is the session working
directory, which can be a folder below the top of the repository. Outside a
repository, each verb gives a correction that the model reads, and the session
continues. A file that still has `git: false`, `kanban: false` or
`enabled: false` in one of the two sections loads: the loader gives a warning
(`doctor` shows it), and the group stays on.

`tools.environment` has one key, `enabled` (default `true`). The tool has
three read-only verbs: `variables` (each environment variable of the agent
process, or the variables that a `name` or a `prefix` selects), `os` (the
platform name and version, the architecture, the host name, the user name, the
home directory, the processor count, the memory and the locale) and `now` (the
date and the time, in an optional `timeZone`). Set `enabled: false` (or
`environment: false`) to set the environment tool off.

```yaml
tools:
  environment: false
```

**Know the environment risk.** The field `variables` of the group `environment` gives the model
each variable of the agent process, and secrets are included. An example is
the web API keys that `tools.web.apiKeys` reads from the environment. The
value goes into the model context and into the transcript. There is no
variable filter. If the agent process holds a secret, set the environment tool
off.

The `tools.marketplaces` list names the marketplaces. Each entry has a `url`,
and optionally a `ref` (a branch or a tag), a `sha`, a `path`, an `alias`, a
`select`, an `autoUpdate` and an `enabled` key. An entry with `enabled: false`
stays in the list and gives nothing. The default list has
one marketplace: the `main` branch of `swissarmyhammer/skills`. It gives skills,
agents and the default model profiles (its `profiles` folder):

```yaml
tools:
  marketplaces:
    - url: https://github.com/swissarmyhammer/skills.git
      ref: main
```

A session start reads each marketplace repository again, thus the default needs
the network. The first session waits for this. A later session starts with the
installed commit, and gets a new commit when it arrives. The fetch goes into the
cache folder `SKILLS_MARKETPLACE_CACHE` when that variable is set. A fetch that
fails gives a diagnostic, and the session starts with no marketplace skill.

A list in a project file replaces the list of the user in its folder only. Each
project list has its own installed commits and its own pins. To use only the local `skills` and `agents`
dotfolder stacks, set an empty list in the user layer or in the project layer:

```yaml
tools:
  marketplaces: []
```

The old name of the key is `tools.skills.marketplaces`. A file that has the old
name still loads, and the agent changes the file only when you change the list:
the write goes to the new name and removes the old name from that file. A file
that has the two names gives a warning, also in `acp-agent doctor`, and the list
of `tools.marketplaces` applies. A file that has only the old name gives a warning
only in `acp-agent doctor`, with the two names and the path of the file.

With an empty list there is no default profile: save a profile file in the
`profiles` folder of the user layer (`acp-agent profiles save`).

The file `state.json` of the marketplace cache has the state of each marketplace,
and it can have a pin. When the agent cannot read the file, each sync keeps the
installed commit. `acp-agent doctor` shows the path of the file. Correct the file
or delete it. A pin that is only in this file goes away with it.

Use the HTTPS form of a marketplace URL. The SSH form (`git@github.com:…`) is
not supported: the skills package gives `unreachable` for it, and the session
then has no marketplace skill.

#### The marketplaces group

The `marketplaces` group of the `graphql` tool and the `marketplaces` GraphQL
endpoint read and change
the list in force of the folder of the session, one marketplace at a time. They
are the only place of these operations: the `skills` tool and the `skills`
endpoint have none. Each marketplace has a `layer`: `USER` for the list of the
user level, and `PROJECT` for the list of the project file.

| Operation (the name that a deny rule uses) | Effect |
|---|---|
| `list marketplaces`, `show marketplace` | Read the list one page at a time (`limit`, `cursor`; the answer is `{"items": [...], "nextCursor": ...}`), and one marketplace with the ids of its skills, agents and profiles. `show marketplace` with no `id` gives the first page. |
| `list diagnostics` | Give the findings about the list and the marketplaces. |
| `add marketplace`, `edit marketplace`, `remove marketplace` | Change the list. |
| `enable marketplace`, `disable marketplace` | Turn one marketplace on or off. A marketplace that is off stays in the list and gives nothing. |
| `sync marketplace` | Install the newest commit, or the pinned commit. |

A write with no `layer` changes the list in force. A write with the layer
`project` in a folder with no project list first copies the list in force. The
skills and the agents of each running session follow the change and each sync.

An agent run can only read the marketplaces: each other operation gives
`CHILD_RUN`. The `settings` tool gives the same refusal to an agent run for a
change that adds, changes or removes a list at `tools.marketplaces` or at its old
name, also through a parent of them, and also when that list does not apply. An
external client can only read them: each mutation of the endpoint gives
`EXTERNAL_CLIENT_READ_ONLY`. An MCP server cannot have the name `marketplaces`.

#### The agents tool

The `agents` tool has no option, thus the config has no `tools.agents`
section. The tool starts an agent in its own session: an agent is a folder
`<id>/AGENT.md` or `agents/<id>/AGENT.md` in a layer of the `agents` dotfolder
stack (`<cwd>/.agents/`, and the user level of
[Settings folders](#settings-folders)), or a folder `agents/<id>/AGENT.md` in a
marketplace of `tools.marketplaces`. In one layer, `<id>/AGENT.md` wins
over `agents/<id>/AGENT.md`, and the root `AGENT.md` of a layer is the default
agent. The agent registry reads the same marketplace
store as the skills. A `start agent` call waits for its run for the settle
period of the session. A run that ends in that time gives its final message
as the output of the call; a longer run goes to the background, and its final
message is injected into the session as a new message, which starts the model
working again. Each run gets the `searchTools`,
`runCode`, `graphql` and `skills` tools, and the root session and the runs read one skills
registry. When the session closes, its agent runs stop first.

The `tools:` and `disallowedTools:` keys in the front matter of an `AGENT.md`
filter the `runCode` of a run with the rule of the root session. The keys
never remove `searchTools`, `runCode` or `marketplaces` from a run. The rule for the `skills`
tool is different in a run. The root session keeps its `skills` tool when its
agent has `disallowedTools: [skills]`, because the `skills` tool gives an
endpoint of the UI. The session logs that it cannot remove the tool. A run has
no endpoint of the UI, thus a run obeys `disallowedTools: [skills]`: the run
has no `skills` tool and no skill search. The `skills:` preload of the agent
of that run still puts the skill bodies into the instructions of the run.

**Know the shell limit.** The shell has no sandbox and no permission prompt:
the agent never sends `session/request_permission` (the `permission` step of
the stub script in tests is the only exception). Only the deny rules (below)
can stop a command. A shell command that no rule denies can read, write and
delete each file that the agent process can reach, and the network is open.

### The GraphQL tunnel

A client reads and changes the data of the agent with the `_sah/graphql/*`
methods of ACP. The agent has one GraphQL endpoint, `sah`, with one schema. A
request names no endpoint. Its document selects a group, for example
`{ settings { sections { items { name } } } }` or `{ rules { list { items { id } } } }`, and a
subscription selects the feed of a group, for example
`subscription { settingsChanged { cursor } }`. The groups are `agents`,
`code`, `environment`, `files`, `git`, `marketplaces`, `mcpServers`,
`profiles`, `rules`, `schedules`, `sessions`, `settings`, `skills`,
`snapshots`, and the group of each session tool factory of the host, for
example `kanban`. `_sah/graphql/endpoints` and `_meta.sah.graphql` of
`initialize` give the schema and the scope of each group.

A group of the session folder needs a request with a `sessionId`; with none it
gives `SESSION_REQUIRED`. A group whose store the session does not have, for
example `code` in the `sandboxed` tool mode, gives `STORE_NOT_BOUND`.

Where this document names a GraphQL endpoint, for example the `models`
endpoint or the `codeContext` endpoint, a client of the tunnel reaches it as
its group: `profiles` for `models`, `code` for `codeContext`, and the group of
the same name for each other one.

### The deny rules

The deny rules of FoundationModelsRules stop work before it runs. The rules
are files in the folders of the table in "The home", in
`<cwd>/.agents/rules/`, and in `<agent folder>/_rules/` of the session agent.
The group `rules` of the `graphql` tool and the `rules` endpoint of each
session edit them. A session has no `rules` model tool.

Each session has one rule gate. The gate checks:

- each tool call of the model, before the tool runs. A denial is the output of
  the call, with the id, the sentence and the reason of each rule;
- the code of each `runCode` snippet with the hard check, and then each call
  inside it with its real values, also a shell command that the code makes at
  run time, and the globals `status`, `cancel`, `notify`, `progress` and
  `fullText`. A denied call gives the snippet the error `RULE_DENIED`;
- each GraphQL field of the `_sah/graphql/*` tunnel whose group marks it as
  an operation of a tool. A denied call gives `RULE_DENIED`, with the rule ids
  in `extensions.rules`, and no field runs. A call with no session uses the
  rules of the working folder of the agent process.

A change of a rule (a mutation of the `rules` group of the `graphql` tool: add,
edit, enable, disable or remove a rule) gets only the hard check, so that a wrong rule cannot stop its
own fix.

The judge is the `flash` slot of the profile. It loads at the first check that
needs it, not at the start of the agent. In the Rules measurement, that first
check took 36 s. Each judge call takes some seconds (3 to 7 s in the Rules
measurement). A check has no time limit. A stop of the turn ends it, and the
work is then denied. A judge that fails denies the work; it never allows it.

Know the cost of a rule with no hint. Such a rule goes to the judge for each new
action that changes something: 30 new command texts are 30 judge calls. A
person writes a hint (`commands: [git push]`, `apps:`)
to make a check faster. The judge never writes one.

A shell command, and a call whose operation the agent cannot know, can do
each thing. Each `actions` hint of a rule keeps its rule for such a call, so
the judge checks it.

Know the `tools` hint. A command in a shell is the tool `shell`, so a rule with
`tools: [git]` is dropped for each shell command, also `git push`. Use
`commands: [git push]` for a command.

## Shutdown and restart

The agent leaves the working agent runs restorable when the process ends in an orderly way. An
orderly shutdown pauses the work. It does not cancel the work. The shutdown happens at the end of
the input, at `SIGTERM`, and at the end of `acp-agent run`. The order is:

1. `RouterSessionDirectory.suspendLiveSessions()`. After this, the journal of each session
   refuses every terminal event, so a run that works stays an orphan in the journal of its
   caller.
2. Each tool call that runs gets the status `paused`, in the session and in each session nested
   in it. A `paused` call gets no final status, neither on the wire nor in the history. Each
   open prompt ends with the stop reason `_interrupted`, and no call gets the status
   `cancelled`.
3. `AgentRunner.stop()` stops the agent runs. A stop marks no run as ended and posts no result.
4. Each session closes, the parent before the child. The history is written, and the MCP
   servers stop.

The shutdown never calls `cancelRuns(caller:)`. It would mark each run as ended, and nothing
would be restored. `acp-agent acp` and `acp-agent run` run the shutdown first, and then wait
until the connections are torn down. The reverse order is wrong: the teardown of a connection
waits for its open prompts, and a prompt that waits for a child can end only after the run
grace. The child would then be complete, and not restorable.

From its first step on, the shutdown also ends the making of sessions. `session/new`,
`session/resume`, `session/fork` and each registration of a session (a nested session too) end
with the coded error `AGENT_SHUT_DOWN` (`data.code`, an internal error). The shutdown stops the
rule watches of the agent, so a session that the agent made later would read a stale rule book.
A host that wants a session makes a new agent. A shutdown that runs while a `session/close` still
ends the surface of its session waits for that end, and a second `session/close` of a session in
its teardown waits for the first one.

A user `session/close` is not a shutdown. It cancels the work with `cancelRuns(caller:)`, and
each run of the session is marked as ended with the reason cancelled. A connection that closes
while the process lives is not a shutdown either: the sessions stay active, and nothing is
suspended.

The history of a `paused` call has no final status. The next `session/resume` reads this as an
interrupted call, and restores the child that the call started (see
[Sub-agent sessions](#sub-agent-sessions)).

## Sub-agent sessions

A sub-agent is an ACP child session. The `agents` tool starts an agent run, and the agent shows
the run to the client as a session with its own `sessionId`. A run can start runs of its own.
The sessions then make a tree. The root of the tree is the session that the client made with
`session/new`. A child session is the same kind of session as a root session. It has a parent
link and a set of permitted methods. No code path is special for a child.

### The sessions and their ids

- The id of a child session is the id of its run. It is the ULID of the Router session of the
  run. The id is the same after a restore, also in the next process.
- No client request makes a child session. `session/new` makes roots only.
- The agent announces a child with a `subagent_update` on the stream of its parent. The
  announcement comes before any message that uses the id of the child. It has the agent name
  as `title`, the agent description, the `capabilities` and the `state`. A run of a run is
  announced on the stream of its parent run, after that parent.
- Each session sends its own events under its own id: text, tool calls, `state_update` and the
  announcements of its own children. The `state_update` of a child is `running` while its run
  works, and `idle` when it ends.
- The final `tool_call_update` of an `agents` call comes after the last update of its child and
  after the final `idle` of that child.
- `session/list` shows root sessions only. A child has its own recording, and the list leaves it
  out.
- A client that reads all sessions in one stream (`subscribeToAllSessions()` of the client
  connection) sees the wire order. `SubagentWireTraceValidator` of FoundationModelsACP checks a
  recorded trace against the rules. The suites `ChildSessionProjectionTests` and
  `SubagentSessionsReplayTests` (both in process) use it.

### What a client can do with a session

Each session has a set of permitted methods. A root session permits every method. A child
session permits only the methods that its `subagent_update` advertises in `capabilities`.
The agent advertises `cancel` only. A method that the set does not name is refused with an
invalid params error. The error `data` holds the session id, the method and the reason. The
handlers of `session/prompt`, `session/close`, `session/delete`, `session/resume` and
`session/set_config_option` check the set. A `session/cancel` for a session that does not
permit it is ignored.

### Cancel and close

- `session/cancel` on the id of a child cancels all the work of that child only: its model
  work, its queued mail, its runs inline or in the background, and the runs of the children
  that it started. The client sees `idle` with the stop reason `cancelled` for the child, and
  for each run that it started. The parent and the sibling sessions go on.
- `session/cancel` on a parent stops all the work that the parent started, at once: a cancel
  is a command, close to a kill. Each child is cancelled, inline or named in the `background`
  list, with its own children. Each open `agents` call of the stopped prompt gets one final
  status `cancelled` with the text "The run was cancelled.", also when its child was inline or
  in the background of that prompt. A schedule is a `SCHEDULE.md` file and not a work of the
  session, so the cancel does not touch it.
- `session/close` on a root session cancels all the runs below it, nested ones too. Each
  working sub-agent sends `idle` with the stop reason `cancelled`, and the open `agents` call
  of the root gets the final status `cancelled`. `session/close` on a child is refused.

### Messages between sessions

The agent shows a message between a caller and a child as `session_message` updates. A message
has two views. The outgoing view is in the transcript of the sender. The incoming view is in the
transcript of the receiver. Each view has its own `messageId`. The outgoing view names the
incoming view in `recipientMessageId` and `recipientSessionId`. The incoming view names the
outgoing view in `senderMessageId` and `senderSessionId`. Both ids come from one key, so the
same message has the same two ids after a restore. Four routes make messages:

- The mail that the `agents` tool sends with `send agent` and `send caller`.
- A message that a run posts to its caller. The outgoing view, with the link to the incoming
  view, comes before the final `idle` of the child.
- The final reply of a run. A run that failed or was cancelled has no reply, so it has no
  outgoing view.
- The result that the agent mails to the caller for a restored run.

### Cold resume

A cold resume is a `session/resume` of a root session that is not live in this process. This
is the case after a restart of the process.

1. The agent restores the root session. It then restores each child whose `agents` call has no
   final status in the history. These children are the interrupted runs. A shutdown of the
   process leaves them like this, because it pauses the calls and does not cancel them. The
   agent builds the tools and the instructions of a restored child from the current agent
   definition. A child whose call has a final status is finished. The agent does not restore
   it, but a replay still sends its history.
2. With `replayFrom: start`, the agent replays the history of the tree before the response. The
   announcements go first, the parent before the child. Then each session sends its history
   under its own id. A replayed announcement has no `capabilities`. A replay sends no
   `state_update` of a child and no request to the client.
3. The agent sends the current `state_update` of the root with its `background` list, the
   `session_info_update`, and then the response. A root that waits for a restored child is
   `running`, not `idle` with `noWork`.
4. After the response, the agent sends the current snapshot of each child, the parent before
   the child: a `subagent_update` with the state, the `capabilities` and the working
   directory, and then the `state_update` of the child. A restored child that the agent starts
   again is `running` in its snapshot, and no `idle` comes before that `running`. A child that did not restore gets one `subagent_update` with no state, no
   capabilities, and the reason in `_meta.sah.restoreFailure`. The same holds for its
   descendants.
5. After the snapshots, the agent starts the restored runs again (the re-drive), the children
   before their callers. Each run gets a first message that says the process stopped while it
   worked. The end of a re-driven child completes the original `agents` call of its caller.
   The agent starts nothing when the root closed, or lost its connection, since the resume.
   A child that did not restore has no run to start. Its original call already ended with the
   status `lost`.

The response is the freshness boundary. All history comes before it. All current state of the
children comes after it. A snapshot of a child is the first update of that child after the
response.

### Hot resume

A hot resume is a `session/resume` of a root session that is live in this process. The new
connection takes over the whole live tree, the root and the sessions nested in it, and the work
goes on. Nothing is torn down: the open prompts stay open, the running sub-agent runs keep
running, and the Router sessions stay as they are. The order is:

1. The agent takes the session for the new connection. Each connection takes each session, and
   the old owner loses it.
2. The agent withdraws the open questions of the tree from the old connection.
3. The agent replays the tree (with `replayFrom: start`), sends the current state, and sends
   the response.
4. After the response, the agent sends the current snapshot of each child, and asks the
   withdrawn questions again on the new owner. A question goes out after the snapshot of its
   child.

### The stub script in tests

The test-only product `acp-agent-stub` is the command tree of `acp-agent` over a stub model. It
imports no session of the agents of the person: it reads no `~/.claude` and no `~/.codex`. The
environment variable `ACP_AGENT_STUB_SCRIPT` names a JSON file that tells the stub model what
each session says and calls:

```json
{ "sessions": [
    { "match": { "promptContains": "<text>" },
      "passes": [ [ <step>, ... ], [ <step>, ... ] ] } ] }
```

- The first prompt of a session chooses its entry: the first entry whose `promptContains` text
  is in the prompt. Each session plays its own copy of the passes.
- A pass is one model call. The passes play in order. After the last pass, and for a prompt that
  no entry matches, each call echoes the prompt.
- A step has one key: `text` (a text delta), `reasoning`, `toolCall` (`name` and `arguments`),
  `gate` (a path: the pass waits until a file exists there, or until one byte can be read
  from the named pipe there; a stop of the run ends the wait while the file is missing),
  `elicit` (a form question to the user; the session needs the `runCode` tool) and
  `permission` (a title: see below).
- The `permission` step sends `session/request_permission` to the client with the title and two
  options: allow once and reject once. The pass waits for the outcome. A selected option lets
  the pass go on, and the script decides what a reject means. A cancelled outcome ends the pass
  with a clear text, as a cancel of an `elicit` step does. The request names the session of the
  run. A child run thus asks under its own session id, one time, and never under the root. A
  `session/cancel` of the child ends the request while it waits. The step plays as a `runCode`
  call, so the session needs the `runCode` tool and the client must answer form questions. This
  step is for tests only: no tool of the agent sends a permission request.
- Each tool call of a pass (a `toolCall` step, and the `runCode` call of an `elicit` or a
  `permission` step) goes through the tool layers of the live model: the no-op check, the
  repetition check and the tool hooks. Thus the hooks get `PreToolUse`, `PreToolResult` and
  `PostToolUse` for the call, and a call that changes a file in a git work tree makes one
  checkpoint on the snapshot timeline. A call that changes no file makes no checkpoint.
- A file that is not valid stops the agent with an error that names the place. It never
  becomes a silent echo.

To start a nested agent, a pass calls the `agents` tool:
`{"toolCall":{"name":"agents","arguments":{"op":"start agent","name":"<agent>","prompt":"<text>"}}}`.
The project folder must hold `.agents/agents/<agent>/AGENT.md`. An agent that starts agents of its
own needs the line `tools: agents` in its front matter. `ChildSessionProjectionTests`
plays a chain of three sessions this way.

## Settings folders

Each settings stack comes from one list of folders (`SettingsFolders`), at two
levels over the built-in level. The session level wins over the user level.

- **The session level** is the project dotfolder of the working directory of
  each session: `<cwd>/.<name>/` for `config.yaml` and `Instructions.md`,
  `<cwd>/.skills/` for the skills, `<cwd>/.agents/` for the agents, and
  `<cwd>/.agents/rules/` for the rules (TestudoApp decision D63; the name
  `.rules` is not used, because Zed has a `.rules` file).
- **The user level** comes from the home of the host (`AgentHome`), which
  `ComposedAgent.compose` and `RoutedACPAgent.init` take as `home:`.

### The theme

The top-level `theme` key of `config.yaml` is one string: `system` (the
default), `light` or `dark`, in any case. Another value is an error that names
the choices. The agent does not read the key: it keeps it in the settings stack
for a host, which reads and sets it through the `settings` endpoint with the key
path `["theme"]`.

```yaml
theme: dark
```

### The session recap

The `sessions.recap` key of `config.yaml` turns the session recap on and off
(D206). When it is `true` (the default), the Router session directory writes a
recap of each root session and each fork: one sentence of at most 200
characters. It writes the recap 20 seconds after a turn that is not trivial
ends, with the `flash` slot of the profile of the session. A turn is trivial
when it ended with a cancel or an error, or when it has no tool call and a reply
of fewer than 280 characters. A new turn cancels the wait. A subagent gets no
recap. In each default profile, `flash` is the same model as `standard`, so the
recap call waits until no turn runs on that model. Set it at the user level
to turn the recap off for each session. Set it at the session level of a folder
to change it for the sessions of that folder only. The session level wins over
the user level.

```yaml
sessions:
  recap: false
```

A host reads and sets the key through the `settings` endpoint, and the model
through the `settings` tool, with the key path `["sessions", "recap"]`, at the
`USER` level or the `SESSION` level. The agent gives the setting to the Router
session directory as its recap policy (`useRecapPolicy(_:)`). The directory asks
the policy for the folder of the session at the end of each turn and again
before the recap call, so a change through the store applies at the next turn
end, with no restart. An outside edit of a `config.yaml` applies after the
watcher of the store reads the file again. When the setting cannot be read, the
agent logs a warning and the recap stays on.

### The Spotlight settings

The `spotlight` section of `config.yaml` holds one switch for each kind of
Core Spotlight item of the app (D214). The app writes and removes the items.
The agent does not act on the keys.

| Key | Default | Items |
|---|---|---|
| `spotlight.enabled` | `true` | All items. `false` in a folder keeps that folder out. |
| `spotlight.sessions` | `true` | The sessions. |
| `spotlight.trashedSessions` | `false` | The sessions in the Trash too. |
| `spotlight.automatedSessions` | `false` | The automated sessions too. |
| `spotlight.tasks` | `true` | The boards and the tasks. |
| `spotlight.library` | `true` | The agents, the skills, the rules and the MCP servers. |
| `spotlight.externalSessions` | `true` | The typed sessions of other agents. |
| `spotlight.settings` | `true` | The settings. |
| `spotlight.commands` | `true` | The commands. |

A host reads and sets each key through the `settings` endpoint, and the model
through the `settings` tool, at the `USER` level or at the `SESSION` level, as
each other key. The app uses the user level of each key, and the session level
of `spotlight.enabled` only.

```yaml
spotlight:
  tasks: false
```

### The Mac cluster

The `cluster` section of `config.yaml` lets the Router run a model across Macs
cabled with Thunderbolt (FoundationModelsCluster). There is one Router for each
process, thus the agent reads the section at the user level only, at its
launch, and ignores it at the session level of a folder. The stub model ignores
it.

| Key | Default | What it sets |
|---|---|---|
| `cluster.enabled` | `false` | When `true`, the Router may split a model across the Macs. |
| `cluster.hosts` | none | The host names of the Macs. None finds them with Bonjour. |
| `cluster.sshKey` | none | The key file of the SSH login. None uses the SSH agent and `~/.ssh`. |
| `cluster.sshKeyPassphrase` | none | The passphrase of `sshKey`. It needs `sshKey`. |
| `cluster.adminPassword` | none | The admin password that turns off Thunderbolt Bridge on a Mac. |
| `cluster.user` | none | The user of a password login. It needs `password`. |
| `cluster.password` | none | The password of a password login, the same on each Mac. It needs `user`, and takes no `sshKey`, `sshKeyPassphrase` or `adminPassword`. |
| `cluster.policy` | `whenFaster` | `whenFaster`, `whenNeeded` (only when a model does not fit on this Mac) or `always`. |
| `cluster.workerDirectory` | none | The folder of `fmcluster-worker` and `mlx.metallib`. None uses the worker bundled in the app. |

Each secret takes only a `keychain:<name>` reference, and a literal secret is a
load error. A `~` at the start of a path is the home folder. Fast synch is
always on. `acp-agent doctor` shows the cluster report of the Router when the
section is enabled, in the `cluster` group (`acp-agent doctor --json` for the
report as JSON).

```yaml
cluster:
  enabled: true
  hosts: [m5u2.local]
  sshKey: ~/.ssh/id_ed25519
```

### The reasoning effort

A model whose chat template has `reasoning_effort` levels gives each session
one more config option (D218): a `select` of category `thought_level`, id
`effort`, name "Reasoning Effort". Its values are the levels of the model in
the order of the probe, with the names of the model. The values have no "Off"
level. Its current value is the level of the Router session. A set with `session/set_config_option` changes the level from the next
turn. A model with no levels gives no such option. When the model of the session
changes, the next announcement gives the levels of the new model.

The `profiles.<name>.effort` key of `config.yaml` is the default level of the
new sessions on the profile `<name>`. `session/new` gives it to the Router
session. A value that is not a level of the model gives a configuration warning
in the log, and the session takes the default level of the model. A host reads
and sets the key through the `settings` endpoint, and the model through the
`settings` tool, at the `USER` level or at the `SESSION` level, as each other
key.

```yaml
profiles:
  large:
    effort: low
```

The `settings` tool of a session also reads the level of its own session with
the query `reasoningEffort { level levels defaultLevel }`, and changes it with
the mutation `setReasoningEffort(input: {level:})`. A call of the `settings` endpoint has
no session and gets `NO_SESSION`.

The `models` endpoint gives the levels, the default level and the Off flag of
each model (`reasoningEffort`), and of the `standard` model of each profile. The
agent records the levels of its resident models in
`reasoning-effort/levels.json` of the local root of the home, thus a model gives
its levels after its first load on this machine, and `null` before it.

### The home

The home holds each folder outside the project that the agent reads or
writes. It has two roots:

- **synced**: the data that follows the user from device to device: the user
  level of each settings stack. The XDG home and the home of `--home` also put
  the projects folder in it.
- **local**: the state of this machine, which never syncs: the hook data and
  the snapshot timelines, the caches (the skills marketplace, the models, the
  router metadata, the install record of the language servers), and the
  machine state of each project, such as the shell store.

An app gives its own two roots and its projects folder with
`AgentHome.makeCustom(synced:local:projects:)`, for example two folders in its
iCloud container and a folder in Application Support. The projects folder can
be outside the synced root.
The `acp-agent` CLI uses `AgentHome.makeXDG(name:environment:)`, which keeps the
XDG folders that the CLI always used. The CLI takes a home folder with
`--home <dir>` (on `run`, `acp`, `config`, `instructions eject`, `doctor` and
`snapshots`) or with the `ACP_AGENT_HOME` variable; `--home` wins. That folder
gives the custom home `<dir>/synced` and `<dir>/local`, with the projects folder
`<dir>/synced/projects/`. With neither, the CLI
uses the XDG home.

| Kind | Custom home | XDG home (the CLI) |
|---|---|---|
| `config.yaml`, `Instructions.md` | `<synced>/` | `$XDG_CONFIG_HOME/<name>/` (default `~/.config/<name>/`) |
| skills | `<synced>/skills/` | `$XDG_CONFIG_HOME/skills/` |
| rules | `Rules/` next to `<synced>/` (D63) | `$XDG_CONFIG_HOME/agents/rules/` |
| agents | `<synced>/` | `$XDG_CONFIG_HOME/agents/` |
| hook data and snapshots | `<local>/hooks/` | `$XDG_DATA_HOME/<name>/hooks/` (default `~/.local/share/<name>/hooks/`) |
| skills marketplace cache | `<local>/skills-marketplace/` | `SKILLS_MARKETPLACE_CACHE`, or its default folder |
| model cache | `<local>/models/` | `HF_HUB_CACHE` or `HF_HOME`, or `~/.cache/huggingface/hub` |
| shell store of a project | `<local>/projects/<key>/shell/` | `$XDG_DATA_HOME/<name>/projects/<key>/shell/` |
| projects folder (one file for each project) | the `projects:` folder | `$XDG_CONFIG_HOME/<name>/projects/` |

With a custom home, no stack holds a folder in the home directory or in
`XDG_CONFIG_HOME`. The agents layer of the synced root is the root itself, so
an agent is `<synced>/<id>/AGENT.md` (or `<synced>/agents/<id>/AGENT.md`), and
the session level is `<cwd>/.agents/`, never the working directory itself. The
settings folders `<synced>/skills/` and `<synced>/profiles/` are not agents,
because `skills` and `profiles` are reserved agent ids (D219). A folder whose
name starts with `_`, for example `<synced>/_rules/`, is never a valid agent
id. These folders are not agents and give no diagnostic. The built-in level is the defaults folder that
`<NAME>_DEFAULTS_DIR` names, for example `SKILLS_DEFAULTS_DIR`, and the
compiled-in `builtin.config.yaml`. `acp-agent config path` shows the layers of
these folders, and `acp-agent doctor` shows the two roots of the home and
whether each one can be written. It also shows the number and the total size of
the shell output files in the local root: the files of each command in the
`output` folder of the shell store of each project, and the file `log` of an
earlier version. Nothing removes them; the user removes them by hand. This row is
information only: the command reads no content of a file and removes nothing.

### The changes of the transcript search

The agent keeps a transcript search index of the sessions of its server in
`<local>/session-search/server/`. A host, for example the Mac app for
Spotlight, reads the changes of that index through
`ComposedAgent.transcriptSearchChanges` (or
`RoutedACPAgent.transcriptSearchChanges`). The value has three reads only:

- `changes()` gives a new `AsyncStream` of `TranscriptSearchChange` for each
  call: `.indexed(session:turns:)` with each turn of a session whose
  transcript changed (after a prompt, a fork or the reconcile at launch), and
  `.removed(session:)` for a deleted session.
- `turns(of:)` gives the turns of one session.
- `allTurns()` gives the turns of each session, for a new Spotlight index.

A slow subscriber loses no state: each change waits until the subscriber reads it,
or until a newer change of the same kind of the same session replaces it.

The host cannot write to the index of the server. Each turn
(`TranscriptSearchTurn`) gives the kind of each chunk, so the host selects the
kinds that it shows. Each chunk of a tool call also gives the title of the tool
call (`TranscriptSearchTurn.Chunk.title`). A long tool call becomes more than
one chunk, and each of these chunks has the same title, but only the text of
the first chunk starts with the title. Thus a host that must not show tool
output (Q71 of Testudo) writes the title and not the text.

### The share of a session

The `sessions` tool has the operations `share session`, `update share` and
`stop sharing`. The agent makes the snapshot of a session from its retained
history (`RoutedACPAgent.snapshot(of:options:)`, the same updates as the
Markdown export), and the host keeps the share. A host gives its share calls as
a `SessionShareHost` to `ComposedAgent.compose(sessionShareHost:)` (or to the
initializer of `RoutedACPAgent`): one call that saves a snapshot as a new
share, one that updates it, one that stops it, one that reads the current
share, and a stream of the changes of the shares from outside the agent. The
agent gives the tool a `HostSessionSharer` over them. With no calls, the share
operations give `SHARING_UNAVAILABLE`. A host can also make a
`HostSessionSharer` itself, with the agent as its `SessionSnapshotSource`.

The agent does not update a share at the end of a turn. A host with a share
whose Keep Updated is on reads `ComposedAgent.turnEnds()` (or
`RoutedACPAgent.turnEnds()`): a new `AsyncStream` of the id of the session at
the end of each prompt and of each turn that a message from another session
started, and updates the share.

### The import of a session of another agent

The `sessions` group of the `graphql` tool has the query `externalSessions` and
the mutation `continueExternalSession`, and the `sessions` tool and the group
read one external session (`read external session`) (D209, D212). The
agent lists the Claude Code and Codex sessions that the host can read with an
`AgentSessionImporter`, the host of the external sessions. A host gives the folder of each source
agent as `importRoots` to `ComposedAgent.compose(importRoots:)` (or to the
initializer of `RoutedACPAgent`): `~/.claude` and `~/.codex`, or the folders
that an app in the App Sandbox holds a bookmark for. A source with no folder
shows in the list as a source with no access, and a continue of a session of
it fails with the code `NO_SOURCE_ACCESS`. The host can replace all the folders while the
agent runs with `ComposedAgent.setImportRoots(_:)` (or
`RoutedACPAgent.setImportRoots(_:)`): an app in the App Sandbox calls it when
the user gives the access to `~/.claude` or `~/.codex` after the launch. The
next list or continue reads the new folders, with no restart. The `acp-agent`
CLI gives the folders of the real home folder, and the folder of
`CLAUDE_CONFIG_DIR` when it is set to an absolute path. When `CLAUDE_CONFIG_DIR` is not an absolute path,
the CLI writes a warning to stderr and uses `~/.claude`.

The index of the external sessions runs no child process and changes no file
of a folder. It keeps the metadata of each session file by path, size and
modification date, so a later read reads only the changed files. Each continue
makes a new session, also for a source that was continued before.

`continueExternalSession` makes a new root session of this agent from a
source session. The folder of the new session is the folder of the call, else
the folder of the source session. The folder must exist, and the host must be
able to read it. The name is the name of the call, else the title of the
source, else
`<agent>-import` (for example `claude-code-import`). When a session of the folder
has that name, the session directory adds the next free number. The new session
has the origin `import`, and `importedFrom` holds the source agent, the source
id, the source path, the date of the last record and the date of the import.

The session holds the full history of the source. The model reads each user
message as a prompt and the agent messages of a turn as one response. A tool
call is a short text in the response (`Tool <title>: <status>`, then its text
output, cut at 4 KB). The model reads no thought, and an image is one line with
its type. The first prompt runs the normal automatic compaction when the history
is larger than the budget. `session/resume` replays the updates of the source,
the export gives their Markdown, and a search finds their words. The import only
reads the source file: it never changes, moves or deletes it.

## Instructions

The base system prompt of a session is the `default` agent: an `AGENT.md`
named `default`, resolved like any other agent (`agents/default/AGENT.md` of
the skills marketplace, then the user layer, then the project layer, where a
root `AGENT.md` of the agents dotfolder also counts). Its body renders with
the tools and the GraphQL groups of the session (`{% if tools.web.enabled %}`,
`{% if graphql.kanban.enabled %}`), and the
bodies of its `skills:` list follow it, for example the `do-task` skill. The
`default` agent is never listed, found or started as an agent.

A client selects the agent of a session at `session/new` with the `agent`
config option. The ACP `NewSessionRequest` has no `configOptions` field, thus
the value goes in `_meta`: `"_meta": {"sah": {"configOptions": {"agent":
"<id>"}}}`. The `session/new` response lists the `agent` select after the
`model` select: `default` first, then each agent that a user can start. The
current value is the agent of the session. An unknown id gives `-32602`. Only
`session/new` sets the agent; a `session/set_config_option` for `agent` gives
`-32602`. The agent of a session comes from, in this order:

1. the `agent` option;
2. else the `AGENT.md` at the root of the `cwd`;
3. else the `default` agent, else the compiled-in floor.

The id of the `AGENT.md` of the `cwd` is `<name>` when the `cwd` is an agent
folder `<synced>/<name>/` of the agent layers, `default` when the `cwd` is the
root of an agent layer, and else the folder name in the form of an agent id
(lower case, `-` in place of each other character, at most 64 characters).
When the `AGENT.md` of the `cwd` is the agent of the session, it is not
repeated as project instructions. When the client selects the agent, the
`AGENT.md` of the `cwd` is project instructions, also when an `AGENTS.md` is
beside it. The recording folder of each session holds its
agent (`session-agent.json`), so `session/resume` and `session/load` compose
the same agent.

An `Instructions.md` replaces the base prompt wholesale, resolved through the
dotfolder stack: the user level (`<synced>/Instructions.md` of a custom home,
or `~/.config/<name>/Instructions.md` of the XDG home of the CLI), then
`<project>/.<name>/Instructions.md`, where the nearest layer wins. Additive
instructions go in `AGENTS.md`. `Instructions.md` replaces; `AGENTS.md` adds.

With no `Instructions.md` and no `default` agent, the base prompt is the
compiled-in floor,
[`Sources/FoundationModelsACPAgent/Instructions/BuiltinInstructions.swift`](Sources/FoundationModelsACPAgent/Instructions/BuiltinInstructions.swift)
— one copy of the text, never mirrored here. It is a minimal fallback with no
workflow, and its doc comment states why.

The instructions of each session start with the compiled-in style text,
[`Sources/FoundationModelsACPAgent/Instructions/StyleInstructions.swift`](Sources/FoundationModelsACPAgent/Instructions/StyleInstructions.swift):
answers in ASD-STE100 Simplified Technical English, the answer first, and a
long answer only when the request needs it. The style text comes before the
base prompt and before each `AGENTS.md`, for each agent. An `Instructions.md`
does not replace it. It is one copy of the text, never mirrored here.
Each sub-agent run, new or restored, also starts its instructions with the
style text, then the `AGENTS.md` text of its working folder, then the body of
its agent. The main session has the style text one time.

In the `sandboxed` tool mode, a compiled-in section comes after the style
text and before the base prompt:
[`Sources/FoundationModelsACPAgent/Instructions/OpenTestudoInstructions.swift`](Sources/FoundationModelsACPAgent/Instructions/OpenTestudoInstructions.swift).
It tells the model that work that needs a shell, a stdio MCP server, a skill
script or code context needs OpenTestudo, and it gives the download URL that
the host gives to `ComposedAgent.compose(openTestudoDownloadURL:)`. With no
URL, the section has no link. In the `open` tool mode, the section is not in
the instructions.

## Design decisions

The code depends on these decisions. The doc comment at each place in the
code gives the local detail.

- **ACP v2 only.** A client that asks for an earlier protocol version gets
  version 2 in a successful `initialize` response. The client then decides
  to disconnect. Extensions go in `_meta`, and an extension value of an
  enum starts with `_` (for example the tool status `_lost` and the stop
  reasons `_no_output`, `_stalled` and `_truncated`).
- **No authentication.** A local agent on the device has nothing to
  authenticate. The agent advertises no `authMethods`, and `auth/login` gives
  `-32601`. The dotfolder name never goes on the wire: `initialize` reports
  the package name.
- **One ACP session is one root Router session.** The ACP `sessionId` is the
  ULID of the root Router session. There is no mapping table, because a table
  can drift and a resume then restores the wrong conversation. A fork is a
  root ACP session of its own (see the next item). A sub-agent is an ACP
  child session of its parent (see [Sub-agent sessions](#sub-agent-sessions)):
  `session/list` does not show it, and it does not accept `session/prompt`.
- **`session/fork` makes a fork through the Router (D205).** `initialize`
  announces `fork` with `_meta.sah.forkCut = true`. A cut in
  `_meta.sah.forkCut` names an ACP message and a side. The agent maps it to a
  turn with the rule of the Router: each delivered mail of a user message or
  of a message of another session is a turn, in the order of delivery, also a
  turn that a compaction folded. An action command such as `/help` delivers
  no mail, so it is no turn. `after` a message keeps its whole turn, and
  `before` a message keeps the turns before it. A cut inside a batch (two
  messages that one answer took) rounds to the edge of the batch. With no
  cut, the fork has the completed turns, also while the answer to the result
  of a background run runs, and a turn that runs goes on in the source.
  The fork works in the folder of its source, with the agent of its source,
  the MCP servers and the additional directories of the request only, and the
  history of the source up to the cut. As ACP states, an omitted or empty
  `mcpServers` or `additionalDirectories` gives none: the fork does not get
  those of the source. The agent writes the history file of each fork, also
  of a fork that copied no turn. The response
  gives its `sessionId`, `configOptions` and `availableCommands`, and
  `session/resume` of the fork replays the copied turns. A cut in the turns
  that a compaction folded, a turn that does not exist and the turn that runs
  give `-32602` with a text for the person. The model forks a session with
  the `graphql` tool, `mutation { sessions { fork(input: {id: "..."}) { id } } }`.
  That fork has the turns of the source up to the last completed turn, also
  when the source is the calling session: the turn of the call is not in it.
  It has the MCP servers and the additional directories of the source. The `index.md`
  record of each fork holds the additional directories that the fork got.
  The Router asks the launcher of the agent to build each fork before it
  registers the fork and sends its first prompt. So the first prompt runs on
  the tools of the agent, and the agent holds the fork from its start: a
  `session/resume` of the fork takes the live fork and cancels nothing. A
  fork restores only by its own id, and the resume of its source does not
  make a second fork. A model slot switch of a source moves each fork that
  the agent holds to the new slot too.
- **An agent run is announced with `subagent_update`.** The agent sends one
  `subagent_update` on the parent session before any message that uses the id
  of the child. The id of the child is the id of its run. The update has the
  agent name as `title`, the agent description, the `cancel` capability and
  the `state`. The update has no `cwd` and no `additionalDirectories`,
  because a run has no public working directory. When an `agents` tool call
  started the run, `_meta.sah.agentRun.toolCallId` names the ACP tool call of
  that call. The announcement waits for that tool call id, and it waits in
  its own task, so one run never holds another run. A run of the host has no
  tool call, so it is announced at once with no link. Later updates carry
  only the fields that changed. The end of the run sends the final `state`.
  A run of a run is announced on its parent run, after the parent. The agent
  sends nothing for a closed session or a closed connection.
- **A prompt is mail.** `session/prompt` puts the prompt into the mailbox of
  the Router session, and the response comes at once: its `messageId` is the
  `MailID` of the prompt. A prompt that comes while another one is open is
  accepted too. The prompt ends at the terminal event of its own mail, so a
  client waits for the first `idle` after the echo of its own `messageId`.
- **The end of a turn sends the generation facts of the turn in
  `_meta["sah/turnUsage"]`.** At the end of each prompt, before its
  `usage_update` and its `idle`, the agent sends one whole-message
  `agent_message`. Its `messageId` is the id of the last agent message of the
  turn, or a new id when the turn sent no agent message. It has no `content`,
  so the patch rules keep the text of the message. Its `_meta` holds the key
  `sah/turnUsage`. A chunk cannot carry the facts, because a client appends
  only the content of a chunk. The value is one object with these fields. All
  numbers are integers, and all times are in milliseconds. A field that is not
  known is absent: it is never `null` and never 0.

  | Field | Value |
  | --- | --- |
  | `model` | The model repo of the slot in use, for example `mlx-community/Qwen3.8-27B-8bit`. |
  | `slot` | The name of the slot in use: `standard` or `flash`. |
  | `effort` | The reasoning effort level of the session. Absent for a model with no levels. |
  | `inputTokens` | The sum of the fed tokens of each generation call of the turn. |
  | `cachedTokens` | The sum of the cached tokens of each call. Absent when no call reported a cache count. |
  | `outputTokens` | The sum of the generated tokens of each call. |
  | `firstTokenMs` | The time to the first token of the first call that has one. A buffered call has none. |
  | `decodeMs` | The sum of the decode time of each call. |
  | `durationMs` | The wall time of the turn, from the open of the prompt to its end. |

  ```json
  {"sah/turnUsage": {"model": "mlx-community/Qwen3.8-27B-8bit", "slot": "standard",
    "effort": "xhigh", "inputTokens": 1834, "cachedTokens": 1200, "outputTokens": 412,
    "firstTokenMs": 640, "decodeMs": 9120, "durationMs": 10380}}
  ```
- **`running`, `requires_action` and `idle` follow the work of the
  session.** The session is busy while Router works (an answer that runs, an
  open background run, or queued run mail) or a prompt is open. `running`
  goes out when the session becomes busy, also with no prompt open, and
  `idle` when it is not busy any more. The `idle` carries the stop reason of
  the last prompt that ended since the last `running`. After only background
  work it has no stop reason. A run that waits only for the user is no work,
  so an open question does not keep the session `running`. While a question
  of the session waits for the user, the agent sends `requires_action`. When
  the question ends, it sends `running` or `idle`. An accepted URL-mode
  question ends only when its flow completes or ends, so the session stays
  `requires_action` while the user works in the browser. The copy of a
  question of a child session sends nothing. A `session/resume` sends the current state
  after the replay and before the response.
- **Every `state_update` lists the background work.** The `background` list
  holds the work that goes on apart from the foreground work. An item is a
  terminal, a tool call, or a running sub-agent session. The list is `[]` when nothing
  goes on apart. An item is listed only after its update went to the client.
  It leaves the list only after its final status or its exit status went to
  the client. When the list changes, the agent sends the state again with the
  new list. A tool call whose terminal runs is listed as that terminal. A
  sub-agent is listed while its session is not `idle`, or while its own list
  is not empty. A `session/resume` with no replay sends the current update of
  each listed item before the state.
- **`session/cancel` is a signal, close to a kill.** It sends `cancelAll()` to
  the Router session, and it cancels each agent run that the session started.
  It stops the queued mail, the model work, each run inline or in the
  background, and each sub-agent with its own sub-agents. Only a scheduled
  agent of the session stays, with its saved copy and its timer. Each open
  prompt ends `cancelled` at once, and its response says so. The next `idle`
  says `cancelled` too when only background work was left. A
  `session/cancel` on the id of a sub-agent cancels only the run of that
  sub-agent and the runs that it started. Its client sees `idle` with the
  stop reason `cancelled`, and the parent and the siblings go on. A `session/close` of a parent cancels all the
  runs below it, nested ones too, and each working sub-agent sends `idle` with
  the stop reason `cancelled`. The `idle` comes when the work of the session ends. You can only stop
  what you stop: model work that ignores cancellation runs to its end, so
  that `idle` can come later than the response, and the client can send
  input before it. With no prompt open and no work, it sends the signal and
  no state update.
- **`acp-agent run` waits for its `idle`.** The headless CLI stops at the
  first `idle` after the echo of its own prompt. That `idle` comes when the
  session has no work, so the CLI also waits for the background runs that its
  prompt started.
- **A pause of the mail delivery is a session update.** Router holds new run
  results when 100 answers in a row had no caller message, and it starts no
  answer for them. The agent then sends one `_mail_delivery_paused` update
  before the `idle`. Its payload is `limit` (the limit in force), `heldCount`,
  `heldMail` (one `{tool, op, completionToken}` object for each held result,
  in queue order) and `message` (one line for a person). The history keeps
  the update, so a resume sends it again. The next `session/prompt` carries
  the held results into its answer and lifts the pause; no update tells of
  the lift. A headless `acp-agent run` cannot send a next prompt, so it
  writes the reason on stderr and exits 6.
- **`/compact` is a signal.** It starts the compaction and returns at once with
  "Compaction started." and the `SignalID`. The compaction entry of the
  session gives the result: the summary, the tokens before and after and the
  summarizer model, or the reason of a failure or a shortfall.
- **There is no gate on a command.** The agent does not advertise or send
  `session/request_permission` (only the `permission` step of the stub script sends it, in tests).
  There is no permission mode, no
  `permissions:` section and no stored decision. A denylist over the command
  text is easy to bypass, and a question that a person answers a hundred
  times each day is not a boundary. The shell runs with no sandbox, and
  there is no `sandbox:` section: a `config.yaml` with one gives the
  unknown-section warning. A shell command runs in the session working
  directory when it names no other directory. The files verbs stay confined
  to the session root set: the `cwd` and the `additionalDirectories`. The
  shell limit above applies.
- **Transcripts are project context, and you commit them.** A session records
  to `<cwd>/.<name>/transcripts/<sessionId>/`: one folder for each session,
  with its transcript and an `index.md`, whose YAML frontmatter holds the
  record of the session (its working directory, title, additional
  directories and last activity). No file is shared by two sessions, thus two
  persons make no merge conflict, and a synced folder has no file that two
  devices write. `session/list` reads the `index.md` of each session folder,
  and lists a session after its first prompt. The projects folder of the
  home holds one file for each project that ran a session, and the
  cross-project `session/list` reads it. No setting moves the transcripts or
  turns them off, so the agent always keeps the context of a project. An old
  `config.yaml` with `transcripts.location` or `recording.level` loads with a
  warning, and the agent ignores the key.
- **No redaction.** The agent records each transcript verbatim. Redaction
  damages the record, and a partial redaction gives false confidence. To
  record less, set `recording.level: off` in the project layer. There is no
  level between `full` and `off`.
- **Client MCP servers are not stored.** The `mcpServers` of `session/new` and
  `session/resume` connect after the configured servers, for that session
  only. Their headers can hold tokens, and the session metadata is committed.
  A client server whose name is the name of an accepted server is refused.
  `tools.mcp: false` refuses the client servers too.
- **An MCP server that does not answer gets the status `failed`.** `session/new`
  and `session/resume` wait for each server. The time limit for one server is the
  value of Multitool (`BackoffPolicy.defaultConnectTimeout`). At the limit, the
  session starts without the server, and the reason in the status tells that the
  server did not answer in time. A cancel of the request (`$/cancel_request`) and
  the close of the connection end the wait at once and stop the process of the
  server.
- **Configured MCP tokens can stay in the Keychain.** An `env` value or a
  `headers` value of a `tools.mcp` server can be `keychain:<name>`, for
  example `Authorization: keychain:github-mcp-token`. The agent gets the value
  from the Keychain item, as for `tools.web.apiKeys`. A reference with no item
  gives one warning that names the server, the key and the reference, and only
  that variable or header is not set. `config show` and `/config` show each
  reference, and show a literal header value as `<redacted>`. A literal `env`
  value shows as it is. `/config export` writes the references and no literal
  header value. A value of a client server of `session/new` is always a
  literal.
- **A secret follows its address.** For each entry with a `keychain:`
  reference (an MCP server, a web API key, the `cluster` section), the agent
  records the address that the entry had when a person last wrote it: the
  `url` of an http server; the `command`, the `args` and the `env` of a stdio
  server; the provider of a web key; the `hosts`, the `user` and the `sshKey`
  of the cluster; and the references of the entry. The record is the file
  `secrets/addresses.json` in the local root of the home (`<local>/secrets/`,
  `$XDG_DATA_HOME/acp-agent/secrets/` for the CLI). It is not in
  `config.yaml`, and it does not sync. A reference resolves only when the
  entry and its address now are in the record. Else the MCP server does not
  connect, the web key is not set, and the read of the cluster fails, with
  the warning "The address of the MCP server “github” changed to <address>.
  Enter its token again in Tools." (`doctor` shows it). The text of an address
  (in the warning, the notice, the history, `doctor` and the log) shows only
  what cannot hold a secret by its shape: the scheme, the host and the port
  of a url; the name of the program of a stdio server and the numbers of its
  arguments and of its environment names (`npx, 3 arguments, 1 environment
  name`); the host names of the cluster; the provider of a web key. The
  record compares a digest of the full address, so a change of a part that
  the text does not show still gives the warning. A person
  writes an entry through the app (a call of the GraphQL tunnel with a viewer
  of a device of the user): a write of the `settings` endpoint, a change of
  the `mcpServers` endpoint, or a token that the person enters again. Such a
  write records an entry only when it sets, changes or confirms an address
  key or a secret key of that entry: not a write of `enabled` or `policy`,
  not a write that changes nothing, and not a rename or a restore of a
  server whose address had no record. The cluster is recorded only by a write
  that sets its `hosts`, `user` or `sshKey`, or by a write of the whole
  section that changes it; a write of its password only never records it,
  and its warning reads "The hosts of the cluster changed to <hosts>. Check
  the hosts in Settings and save them." A secret key of the cluster that names
  a free Keychain item (not `cluster-<key>`) has one more record, of the item
  name. Only a write that names that key, or a write of the whole section
  that changes its reference, records it. Thus a person who saves the hosts
  does not confirm an item that a file edit or a model put in the key. A
  write that is not a person's can name only `cluster-<key>` in a secret key
  of the cluster (`SECRET_NOT_OWN_ITEM`). A new session of a device of the
  user shows the notice "The cluster is off." when the section is refused. A
  save of `tools.mcp` that gives two servers one name is refused
  (`INVALID_VALUE`), and no server of a name that two servers have gets a
  secret. A person who moves a server to the Trash keys its
  record to the Trash record, and a restore records the server only when
  the Trash record still has that address. A save of the `mcpServers`
  endpoint moves a Keychain item only with its server, at a rename, a move to
  the Trash or a restore, and only the own item of that server. A server whose
  name holds a `.` owns no item. A write with no viewer (a model, the
  `settings` tool) never makes a record, and drops the record of each entry
  that it adds, changes or removes. The first load of a home with no record
  file records each entry of the user level one time (trust on first use),
  writes the list to the log, writes a mark beside the record, and the first
  new session of a device of the user shows the list in one notice: "Tokens
  are now tied to these addresses:". A first record that cannot be saved, a
  record that cannot be read, and a record that is gone after its mark all
  fail closed: no reference resolves. A project entry gets no first
  record. `doctor` lists each recorded entry and its address.
  After a hand edit of `config.yaml`, a person enters the secret again in
  Tools of the app (or through the MCP server registry of the app), which
  records the address of now. The command line has no such path: it comes
  with the decision of the user on a bind in the Keychain, because a shell
  can edit the record file itself. The limits of the record: a process of
  the user, such as a command of the shell tool of a model, can edit or
  remove the record file; a stdio server can keep its command, its
  arguments and its `env` and change what it runs (a script file,
  `npx <package>@latest`); the working folder of a stdio server is not in
  its address; the record is for one Mac, so a second Mac trusts its first
  load too; and each ACP connection over stdio or in memory counts as a
  device of the user, so a shell of a model can start `acp-agent` and write
  as a person, or start it with `--home` of its own folder, whose first load
  trusts that configuration (the Keychain service does not depend on the
  home). The shell is the boundary. The files tool of a session whose folder
  holds the local root of the home (for example a session in `~`) can read
  and write the record file by its path; its search verbs skip the folder.
  Only a bind that the Keychain holds closes these limits. A write
  of `tools.mcpTrash` through the `settings` endpoint or tool is refused for
  each caller (`MCP_TRASH_READ_ONLY`): the Trash changes through the
  `mcpServers` endpoint and tool only.
- **An external client reads and changes no setting.** A client with the
  trust `external` gets `UNTRUSTED_CLIENT` for each read of the `settings`
  endpoint (`setting`, `sections`, `problems`, `cursor`, `reasoningEffort` and
  the `changes` subscription), the same code as the `mcpServers` endpoint, and
  `EXTERNAL_CLIENT_READ_ONLY` for each change. A setting can hold the `env` of
  an MCP server and the settings of a project folder that the client does not
  own. A device of the user reads and changes each setting. This refusal
  protects the direct read only. A client that knows a session can prompt it,
  and the `settings` tool of that session reads the settings for the model
  with no viewer, as the shell of that session can read a file. The boundary
  for the model is the gate of the deny rules of the user, not this endpoint
  (see "The deny rules"). Through the
  endpoint and through the tool, a secret key never shows a literal value: a
  read gives its `keychain:<name>` reference, or `<redacted>` for a literal
  of a file, and a change refuses a literal with `SECRET_NEEDS_REFERENCE`. The
  secret keys are `tools.web.apiKeys.<provider>`, the `headers` of each
  `tools.mcp` server, `cluster.password`, `cluster.adminPassword` and
  `cluster.sshKeyPassphrase`. An `env` value of an MCP server is not a secret
  key.
- **An external client changes only the board of its own sessions.** A client
  with the trust `external` can read and change the `kanban` board of the
  folder of a session that it owns or started, and no other board: the tunnel
  checks the folder of the call (`requireVisibleFolder`), and Kanban gives each
  other board `unreachableBoard`. This is a decision of the user (2026-12-07,
  "Keep it as today"), so no `kanban` mutation refuses such a client.
- **Each connection that knows a session id can call each method on that
  session.** This is a decision of the user (2026-12-07, "Keep it as today").
  The owner of a session is a rule for the traffic that goes OUT to the
  client, and not for the requests that come IN (D11, D120 c):
  - Who can call: each connection that sends the session id. The agent does
    not compare the connection of an inbound request with the owner. This is
    true for `session/prompt`, `session/cancel`, `session/close`,
    `session/delete`, `session/set_config_option` and `session/fork`, for a
    connection with the trust `external` too, and for a nested session too.
    The only check of an inbound request on a session is the set of permitted
    methods of that session (see
    [What a client can do with a session](#what-a-client-can-do-with-a-session)).
  - Who gets the traffic: the owner only. The owner is the connection that
    made the session, or the connection that took it last with
    `session/resume`. A nested session has the owner of its nearest ancestor
    that has one. Each update and each request for the user (a question, a
    permission request) goes to the owner, and to no other connection.
  - The effects: after a take, the old owner can still prompt, cancel,
    close, delete and fork the session. The old owner then gets no update of
    the session, also not the updates of its own prompt; only the response of
    each of its requests comes back to it. A fork copies the
    history of its source, so a fork that the old owner makes copies the
    turns that the new owner added after the take. The connection that asks
    for a fork owns that fork.
- **A settings write keeps each template of the user in its place.** A
  `config.yaml` can hold template expressions (`{{ ... }}`). A write of the
  `settings` endpoint or tool keeps each expression of the file as it is: the
  store puts each one back in its place after the change. A change can never
  copy an expression of the user to a new key or value: a change whose key or
  value holds the internal text of a kept expression
  (`acp_settings_template_<n>_end`) is refused with `TEMPLATE_NOT_KEPT`, for
  each caller. A child agent run cannot add, change, move or remove template
  syntax at all (`CHILD_RUN`), because a template can give a different value
  at a later load. A key or a string that starts with U+FEFF is refused with
  `INVALID_VALUE`, because a load drops that character and would read a
  different key. Each other key that is not a simple word is written
  double-quoted, so one key stays one key.
- **A capability is on until the configuration sets it off.** Set
  `tools.<name>: false` to set one capability off. There is no switch that
  sets all tools off.
- **Unknown and closed sessions.** `session/prompt` and
  `session/set_config_option` give `-32602` for an unknown or a closed
  session; a closed session must be resumed first. `session/resume` of a
  closed session succeeds. `session/close` of a closed session succeeds.
  `session/delete` succeeds also when the session does not exist. A closed root session leaves
  the session table of the agent at the end of its close, so the table does not grow with each
  closed session. The agent reads a closed session from the session store on disk: the folder of
  the session is there, and no Router session of it is live.
- **`session/delete` moves the session to the Trash.** The agent advertises
  the Trash (`_meta.sah.trash` in the `initialize` response) and serves
  `_sah/session/trash`, `_sah/session/putBack` and `_sah/session/emptyTrash`.
  `session/list` gives no session in the Trash unless `_meta.sah.trash` is
  `only` or `include`. Empty Trash is the one delete: it removes the
  transcript directory, the index record, the search items and, for the last
  session of a working directory, the snapshot timeline. A version that git
  has stays in the git history.
- **A compaction changes only the model context.** The ACP history keeps each
  message with its id, and a compaction is one more entry in it. A resume
  replays the ACP history that the agent keeps in `session-history.json`,
  never the Router journal.
- **A `resource_link` reads only a file in the root set.** The agent reads a
  `file://` URI through the `files` capability. It refuses each other scheme,
  with a reason: a fetch that the user did not ask for is not permitted.

## Documentation

`swift test` runs the hermetic suites;
`swift test --package-path IntegrationTests` runs the tiers that spawn a built
binary or load a real model. `swift test --package-path Benchmarks` runs the
measurements, only on demand (see [`Benchmarks/README.md`](Benchmarks/README.md)).

Each of the three packages resolves its own graph into its own
`Package.resolved`, and git ignores each of these files. Before you build
`IntegrationTests` or `Benchmarks`, run `swift package resolve` in that package,
then `Scripts/check-pin-drift.sh`. The script fails when a nested package pins
a package of the root at a revision that is not the root revision, and it names
each such pin. `Scripts/check-pin-drift.sh --align` gives each such pin the
root revision. Then resolve the nested package again and run the check again.
A nested graph with an older Extras than the root got two `Marketplace` targets
and did not build (2026-12-08).

A nested package resolves only in a checkout whose folder has the name
`FoundationModelsACPAgent`. `.package(path: "..")` takes the name of the root
package from its folder, and the nested manifests use that name. Thus a
worktree with a different folder name cannot build `IntegrationTests` or
`Benchmarks`: the resolve stops with "unknown package
'FoundationModelsACPAgent'".

The agent uses the telemetry APIs only: swift-log, swift-distributed-tracing
and swift-metrics. By default it exports no telemetry: log records at
`warning` and up go to stderr, and tracing and metrics stay no-op.
`acp-agent acp --telemetry-file PATH` also appends each log record at `debug`
and up, each span when it ends, and each metric recording to `PATH`, one JSON
object for each line with a `type` of `log`, `span` or `metric`; stderr keeps
its `warning` records. Each stage of the start (the router, the profile choice, the
configuration, the rule book, the resident profile, the rule gate, the search index, the
external sessions and the schedules) writes one span `FoundationModelsACPAgent.startStage` with
the stage in `start.stage`, so the file shows which stage holds a slow start. The file holds no
error description and no span status message, only the type name of an error. The log record
of `session/cancel` carries `cancel.signal_id`, the `SignalID` of its `cancelAll()` signal. That key
replaces `cancel.result`, which an earlier version wrote. The OTLP exporter (`swift-otel`) is not a
dependency until SwiftPM 6.4.1, because SwiftPM 6.4 `update` loses the traits
that the root manifest sets on a dependency
(swiftlang/swift-package-manager#10397).

## License

No license file is currently published in this repository.

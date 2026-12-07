---
comments:
- actor: claude-code
  id: 01m96rc888yfcwxyxgxg3x223g
  text: 'Message of the coordinator (2026-12-06): keep FoundationModelsMetadataRegistry at 6514a953 in each package move, before d5a8331. That commit has the stored catalog format version 2, and version 3 comes soon. Each new version drops a stored catalog and embeds it again, which is about 100,000 items for the session search. The coordinator sends the commit with version 3. Take it one time, with this card.'
  timestamp: 2026-12-06T22:42:45.640732+00:00
- actor: claude-code
  id: 01m96tbfsfyvg0j5x25ze6vbrz
  text: 'Fact for the registry move (coordinator, 2026-12-06): Extras f223d8b has `PooledEmbedding.embeddingIdentity`. Our `ProfileEmbedding` wraps a `RoutedEmbedder`, so it needs a value from Router for it, never an `ObjectIdentifier`. Not now; with this card.'
  timestamp: 2026-12-06T23:17:17.743299+00:00
- actor: claude-code
  id: 01m96ttn6pgq217r5gryxa1ymy
  text: |-
    Facts for the one move of FoundationModelsACP and the registry (coordinator, 2026-12-06). Not now.
    - FoundationModelsACP 501af55 is on a branch, not on `main`, until the registry has its Search 5. It gives one search item for each message.
    - It removes `SessionSearchChunker.maximumChunkLength` and `SessionSearchChunk.ordinal`. We use these in `TranscriptReadableChunks.swift` and `TranscriptSearchItem.swift`.
    - The id of an item is the ACP id of the entry. An item has all the text of its message (the longest in three real sessions: 30,674 characters). The number of items falls (598 to 256, 349 to 57, 154 to 100).
    - Take it together with the registry commit that has the stored format version 3, in one move.
    - `HTTPServerTransport.maximumBodyBytes` has no default from d544d3b on, and a host must give it. A search of 9f384474 finds no use of `HTTPServerTransport` in this package. If a later change uses it, give a value with a named source, or bind to the loopback interface and say so.
  timestamp: 2026-12-06T23:25:34.806305+00:00
- actor: claude-code
  id: 01m96vfhds8e3wme0wx4k8p3h3
  text: |-
    More facts for the move to the registry with stored format version 3 (coordinator, 2026-12-06). Not now. They are not checked in the code yet.
    - Router 1820b80d: `RoutedEmbedder` has the public `tokenLimit()`, `tokenCounts(of:)` and `embeddingIdentity`, but it does not conform to `PooledEmbedding`. Our `ProfileEmbedding` must forward all three. If it does not, the registry gets "not known": a long text is not cut into parts, and nothing is shared. Add a test for each of the three.
    - `tokenCounts(of:)` adds no prefix. A prefix of `embed(queries:)` or `embed(documents:)` uses some tokens of the limit.
    - The registry gets the new case `MetadataDiagnostic.embeddingTokenLimitUnknown`. The `switch` in `Search/TranscriptSearchIndex+Catalog.swift` `log(_:)` has no default and needs this case.
    - `update` of a searcher will return before the embed. `waitForSaves()` waits for the embed and then for each save, so it can take as long as the embed. Check each time limit at the end of our process.
    - Multitool will have a port `SessionQuerySearcher` for the registry query, and an optional port for the messages of `read session`. The message number comes from `SessionEntry.messageNumbers(of:)` of FoundationModelsACP 9d2425b.
  timestamp: 2026-12-06T23:36:59.065981+00:00
- actor: claude-code
  id: 01m971t3yzxch1enntrsmh271k
  text: 'A fact for the move of Skills, which comes with this registry move (coordinator, 2026-12-06): Skills 3dd464c gives the finding `FAILED_RENDER`. In Swift its `ERROR` is `SkillDiagnostic.Severity.skip`, but such a skill IS in the catalog. Code that reads `.skip` as "the skill did not load" is wrong for it. A text search of our Sources at 7f5304ac finds no `.skip` of a skill diagnostic. Check again each place that reads a `SkillDiagnostic`, the doctor first.'
  timestamp: 2026-12-07T01:27:37.183336+00:00
- actor: claude-code
  id: 01m972a3wxrbc7zv3zwjsd5gxq
  text: 'A fact for the move of Agents, which comes with this registry move (coordinator, 2026-12-06): Agents 9880066 needs Extras ae6ffce or later. It adds `AgentDiagnostic.Code.failedRender`, and a `switch` over the codes with no `default` must add it. Its severity `skip` now also means "in the catalog, but does not start".'
  timestamp: 2026-12-07T01:36:21.405369+00:00
position_column: todo
position_ordinal: 8d80
title: Transcript search uses the one search of the registry
---
## Context

Decision of the user (2026-12-06): search is general. FoundationModelsMetadataRegistry has the one query syntax and the one search, and it works the same for each noun. No noun has a query parser, a key list or a filter of its own. The purpose of a general metadata registry is that search does not work differently for each noun.

The metadata of an item is general: its YAML metadata (each key and value), `name`, `description`, `tags`, and the dates `created` and `updated`. A `key:value` term of a query matches the metadata key of the item, whatever the noun is. A noun adds nothing to the syntax: it only gives the metadata of its items to the registry.

The contract is the section "The search" of `TestudoApp/features/catalog-contract.md` (TestudoApp, newest `main`). Read it before you start.

General rules: no caller breaks; `search(intent:limit:)` and an item with no metadata work as before. Make each test deterministic. Write file content in ASD-STE100 Simplified Technical English.

## What

- The items give their metadata. A chunk item: `parent` (its session), `from` (its kind: `user`, `agent`, `message`, `tool`, `plan`, `thought`), `author`, `created` and `updated`, and the keys of its session that a query filters on (`agent`, `folder`, `tags`, `archived`). A session item: `name` (the title), `description` (the recap), `tags`, `agent`, `folder`, `archived`, `created`, `updated`. An external item: `name`, `folder`, `branch`, `source`, `updated`.
- The catalog has the default query `not:archived -from:thought` as data, so an archived session and a thought show only when the query asks.
- Delete `Search/TranscriptSearchFilter.swift` and the over-read logic of `TranscriptSearchSessionCollector`: the registry applies each term inside the search, pages, and groups the chunks by `parent`.
- The access rule (what a viewer can see) goes to the search as `visible:`.
- The answer of a search is the same as before for the cases of the tests.

## Tests

- The existing transcript search tests.
- A catalog where most matches do not pass a date term still gives a full page.

## Rules

- This package writes no query parser, no key list and no filter after the search. If a case looks special, do not write code for it: send it to the coordinator (session `swissarmyhammer-92`), who gives it to the registry session as a general rule.
- Do this after FoundationModelsMetadataRegistry has pushed its tasks Search 1 to Search 3; the coordinator sends the commit id.
## No scores (decision of the user, 2026-12-06)

'we should NOT return scores from metadata registry - it's just a temptation to put meaning into a value that is only useful for ranking'. The result of the session search loses the score of a session and of a hit. The order of the sessions and the hits is the result. The lexical gate (`TranscriptSearchIndex+Search.swift:205-228`) reads signal scores to drop matches: it goes away, because a retrieval-only result is an order with no claim of relevance.

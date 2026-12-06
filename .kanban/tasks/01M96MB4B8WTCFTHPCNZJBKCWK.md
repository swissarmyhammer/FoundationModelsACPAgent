---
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

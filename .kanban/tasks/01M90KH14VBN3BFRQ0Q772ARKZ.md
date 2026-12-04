---
position_column: done
position_ordinal: ffffffdc80
title: Transcript search snippets show raw tool-call JSON and Markdown
---
## What
The snippets of the transcript search show raw tool-call JSON and Markdown (seen in Testudo, 2026-12-04, query "jensen"). Examples of bad snippets:
- `Affairs","url":"https:\/\/variety.com\/2026\/digital\/news\/j...`
- `has ties to the chipmaker\",\n \"url\": \"https:\/\/www.cnbc.com\/...`
- `**12.7%** ... **Nvidia**`
- a hit whose snippet is only the tool title "runCode".

Cause: the indexed text of a tool call is its title plus the raw text of its content, which is often JSON (also JSON in a JSON string). The text of agent messages keeps its Markdown marks. A match with only the cosine signal (or a trigram match with no word match) gives a snippet with no matched word.

Fix at the source, in the search of this package (Sources/FoundationModelsACPAgent/Search/):
- Make a readable text of each chunk before the index reads it: the title of a tool call one time, then the unescaped string values of JSON content (no keys, no quotes, no escapes such as `\/`, `\n`, `\"`), also for JSON in a JSON string. Markdown becomes plain text (no `**` marks, link text in place of `[text](url)`). Each URL becomes its host.
- Join the pieces of one long tool call before the conversion, so that JSON that the chunker cut still parses.
- Never give a hit whose snippet has no matched word. Never give a snippet that is only a tool title.
- BM25 ranks the readable text, so JSON keys such as "url" do not match a query.
- A new key form of the stored catalog, so that a stored catalog with raw text is built again.

## Acceptance Criteria
- [x] A snippet never holds `","`, `\/`, `\"`, a literal `\n`, `**` or `](`.
- [x] A snippet of a tool call holds its title at most one time.
- [x] A URL in a snippet shows only its host.
- [x] Each hit of a query with text has at least one matched word.
- [x] No hit has a snippet that is only a tool title.
- [x] The query "url" does not match a tool call only through its JSON keys.
- [x] The ranking still gives the right entry first for a word in a JSON value.
- [x] `swift test` is green.

## Tests
- Unit tests of the readable text: JSON objects and arrays, JSON in a JSON string, JSON that a cut made invalid, Markdown emphasis, links, images, code, headings, tables, URLs.
- Unit tests of the search with synthetic transcripts that hold the inputs above (no real user data): the old raw forms are not in any snippet, each hit has a matched word, no snippet is only a title, a JSON key does not match, and the right entry ranks first.

#search #bug
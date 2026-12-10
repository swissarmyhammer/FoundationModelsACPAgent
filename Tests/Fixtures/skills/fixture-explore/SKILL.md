---
name: fixture-explore
description: >-
  Understand unfamiliar code before you change it. Use when the task says
  explore, investigate, how does this work, who calls this, or what does a
  change touch.
license: MIT
metadata:
  author: FoundationModelsACPAgent tests
  version: "1.0.0"
---

# Explore the code

FIXTURE-EXPLORE-BODY

Do the work in this order:

1. `await tools.graphql('{ code { symbols(path: "<file>") } }')` for the table
   of contents of a file.
2. `await tools.graphql('{ code { symbol(name: "<symbol>") { items { name file { path } startLine endLine source } } } }')`
   for the source of one symbol. Do not read the whole file.
3. `await tools.graphql('{ code { symbol(name: "<symbol>") { items { callers(depth: 1) } } } }')`
   for the callers, before you change a symbol.

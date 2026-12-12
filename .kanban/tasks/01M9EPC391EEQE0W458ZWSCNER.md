---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9eyh68ptaxcdexsarey5ajf
  text: 'watcher/one 3a7669dd + 57d4ae99: MCPSessionConnections(logger:transports:) with our builder (secret resolution through the address record; user level only, by decision); full-session test MCPEditReconnectTests (first connect gets the token; a non-person edit of args reconnects with no token; a person''s edit reconnects with it) — written, not compiled until ACPClient and Kanban. The StdioServerProcess env: it is Multitool''s public type kept by MCPServerPool; asked Multitool for a shutdown handle without env.'
  timestamp: 2026-12-10T03:04:14.358864+00:00
- actor: claude-code
  id: 01m9eyhwzhaekyvnp695azkptc
  text: 'Multitool card ^ezkfjfm (in work): MCPServerPool keeps only a shutdown handle (pid + process handle, no env, no command line); StdioServerProcess.env stops being public, kept privately only for a respawn and dropped when the process ends; a test shows no object reachable from the pool holds the env. Small named break of our `add(process:)` call and any `.env` read; id and lines follow.'
  timestamp: 2026-12-10T03:04:37.617518+00:00
- actor: claude-code
  id: 01m9fv8jg33ee6mvgfg0va1esr
  text: 'TRIAGE 2026-12-10: DONE ON watcher/one (not main) — 3a7669dd (MCPSessionConnections(logger:transports:) with our guarded builder, MCPEditTransports.swift), 57d4ae99 (MCPEditReconnectTests) and c1aaf981 (the pool keeps only the shutdown handle, never the env). 132d0e1a then builds the tests on the newest mains. It is on origin/watcher/one only. Still to do: tell TestudoApp the codes MCP_SERVER_EDITED/DISABLED/TRASHED.'
  timestamp: 2026-12-10T11:26:20.675982+00:00
- actor: wballard
  id: 01m9n23fk95caahm2ww26r2q8z
  text: 'MCPSessionConnections takes our guarded transport factory (3a7669dd); a model''s edit reconnects without the secret and a person''s edit with it (57d4ae99); the pool keeps only the shutdown handle (c1aaf981). Tests: MCPEditReconnectTests. Closed by the board sweep of 2026-12-12 against main 7fc77ca7.'
  timestamp: 2026-12-12T12:02:06.057890+00:00
depends_on:
- 01M9EKVBXDHQ93FGTX2M9DF7C5
position_column: done
position_ordinal: ffffffffcf80
title: 'Multitool 144b4947: give MCPSessionConnections the transport factory, with the address check of hotfix 3'
---
Multitool main 144b4947 (security): an edited MCP server must not reconnect with its OLD address or secret. Give `MCPSessionConnections(logger:transports:)` the same transport-factory builder that MCPComposition uses (it resolves `keychain:` references); then an edit changes each running session's server at once (enable connects with the new settings; an enabled server closes and reconnects). With the old init(logger:), an edit only disconnects and calls get MCP_SERVER_EDITED until a new session. MUST: that factory's secret resolution passes the SAME guards as a load (hotfix 2 SecretReferenceGuard, and hotfix 3's address record ^m9df7c5): a model's edit of a server's url/command/args reconnects WITHOUT the secret, with the person notice. New contract codes: MCP_SERVER_EDITED (with MCP_SERVER_DISABLED, MCP_SERVER_TRASHED) → tell TestudoApp. ALSO check: our StdioServerProcess list keeps env values (resolved secrets) in memory for shutdown — keep only what shutdown needs (the pid/handle), not the env. Do at the joined set's move (pin Multitool ≥ 144b4947). Test: edit a running session's server url by a model → reconnect has no secret; by a person → reconnects with the secret.
---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9ck14asf3h18v5t4f78khmh
  text: 'MERGED main 29b9fae3 (help/g4bz6t5 a8b36051): the log has the step kind and the marketplace ids only. OPEN (person-visible, new card): the raw git error text still reaches a PERSON in two places: `MarketplacesDoctor.launchCheck(of:)` (Doctor/MarketplacesDoctor.swift; joins "<id>: <git error text>" from `MarketplaceLaunchSync.state` `.failed(errors:)`; shown by a host that gives the launch, e.g. TestudoApp) and `AgentComposition.marketplaceProgressLine` (Sources/acp-agent/AgentComposition.swift; stderr "The sync of the marketplace <id> failed: <error>"). Later: log the typed cause code (Marketplaces) in public.'
  timestamp: 2026-12-09T05:04:44.889707+00:00
position_column: done
position_ordinal: ffffffff9780
title: 'The marketplace sync log line can print a secret: the raw git error text goes to the log whole'
---
From TestudoApp (2026-12-08). `Sources/FoundationModelsACPAgent/Configuration/MarketplaceLaunchSync.swift` `record(_:)` (~:224): the metadata `eventKind: "\(step)"` prints the whole `ProfileMarketplaceProgress`, and for `.finished(.failed(id, error, _))` that holds the raw error text of git/libgit2, which can hold a remote URL with a token. The comment "A marketplace event carries no URL and no credential" is false for the error text.
FIX: the log line (and its metadata) carries the step KIND and the marketplace ID only (public); the raw error text is NOT in the log (or only through a private log value if ACPAgentTelemetry has one: check how ACPAgentTelemetry writes; swift-log has no privacy, so leave it out). Correct the comment. Check also `run.errors` ("\(id): \(error)"): where is it shown, and does it reach a log or a client? If it reaches a log, the same rule. When Marketplaces lands its typed cause (foundationmodelsmarketplaces-41), log the cause CODE in public (a later pin).
TEST first: a failed step whose error text holds `https://user:token@host/repo.git` makes a log record (capture the log handler, as other telemetry tests do) that holds the id and the kind and does NOT hold the token or the URL. #security
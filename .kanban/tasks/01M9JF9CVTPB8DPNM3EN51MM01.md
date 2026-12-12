---
comments:
- actor: wballard
  id: 01m9jg69k8rgwhkpz5d1ptth5b
  text: 'Coordinator 2026-12-11: step5-tool merges into Marketplaces main TODAY despite the step 5 hold, so MarketplacesTool leaves Marketplaces main. ACPAgent main still mounts it: do NOT move main''s Marketplaces pin past 1a54e8c. lane/step5 takes the new Marketplaces main in place of step5-tool 0a63f9b (id to come). Code for the setting is on branch lane/market-timeout (in test).'
  timestamp: 2026-12-11T12:10:34.984215+00:00
- actor: wballard
  id: 01m9jhawd90bs850dg6xv2xeny
  text: 'Marketplaces step 5 main: 951f0c47bcd9dc1b669b3a7747a3c4d859a74950 (required fetchTimeout, no MarketplacesTool): the pin for the move after the app GO (with Rules c35114e0, Agents 5d18bf5d -> a newer id, CodeContext 42e62730, ACP e50b3c7f; Multitool and ACPClient to come).'
  timestamp: 2026-12-11T12:30:33.897761+00:00
- actor: wballard
  id: 01m9jjtpe077v7hwnsyhzrmghr
  text: 'Note: appfinal3 full run on m3u1: aCancelEndsTheWaitOfAToolForkForItsCallRecord failed after 1749 s (waits on a file event; m3u1 fseventsd sick). Re-run of the suite on m5u1 in progress.'
  timestamp: 2026-12-11T12:56:40.640222+00:00
- actor: wballard
  id: 01m9n23bztbmm27ba092186gd8
  text: 'The setting tools.marketplaceFetchTimeoutSeconds (default 60, positive whole seconds, no off switch) is on main (da4875ac, in main through the step 5 merge). Test: MarketplaceFetchTimeoutTests. Closed by the board sweep of 2026-12-12.'
  timestamp: 2026-12-12T12:02:02.362133+00:00
position_column: done
position_ordinal: ffffffffcd80
title: 'Marketplace sync time limit: tools.marketplaceFetchTimeoutSeconds, default 60'
---
The user's decision of 2026-12-11 (relayed by swissarmyhammer-4e): a sync of a marketplace has a time limit of 60 s by default, configurable in config.yaml as tools.marketplaceFetchTimeoutSeconds (whole seconds, positive; anything else is a config error). No off switch. Not a public parameter; nothing for TestudoApp. SettingsProfileMarketplaces passes MarketplacePolicy(fetchTimeout: .seconds(value)) for each store and cache read (Marketplaces removed the default). The key does not exist yet; SettingsProfileMarketplaces.policy is static today, so the value must reach layers(), makeLiveStore and the launch sync. Do it on main and lane/step5, after the app security update. Tell foundationmodelsmarketplaces-b6 and swissarmyhammer-4e the commit ids.
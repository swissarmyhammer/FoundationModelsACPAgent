---
comments:
- actor: wballard
  id: 01m9p621atsws0g55nqxgphyxr
  text: 'lane mcp: started'
  timestamp: 2026-12-12T22:30:27.418962+00:00
- actor: claude-code
  id: 01m9qkpqwp4cftykr2aaaqbkks
  text: 'Landed 5e1d1d25: a disable that ends the first connect keeps the server attachable and its processes in the pool; the enable connects with a new process. Test: MCPSessionDisconnectTests.anEnableAfterADisableDuringTheFirstConnectConnectsTheServer (green with MCPConnectEndTests, HTTPElicitationTests on pins10).'
  timestamp: 2026-12-13T11:48:11.798250+00:00
position_column: done
position_ordinal: ffffffffffc980
title: Enable after a disable during the first MCP connect cannot reconnect the server
---
On main (since the background connect, c877e096): a person who disables an MCP server while its first connect still runs, then enables it, cannot reconnect it. The disable shuts down the server process; the enable has nothing to reconnect. Fix: keep the server attachable and give the enable a fresh StdioServerProcess. Found by lane pins6; see the comment on card qrhr10r. Test: MCPSessionDisconnectTests anEnableConnectsTheServerAgain was made deterministic in 357aa302, so a real test for this case is still owed.
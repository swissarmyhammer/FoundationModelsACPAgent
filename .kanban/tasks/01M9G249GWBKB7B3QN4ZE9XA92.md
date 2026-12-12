---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9g2dc08w3829n5n0yaeyrxj
  text: 'Research: `MCPSecretKey` is already public in Multitool (0d7d35bd, MCPServerEntry.swift), with `keychainItemName(server:)` and `keychainReference(server:)`; Multitool is another repository, so no change there. The service of the items is `KeychainSecretStore.service` of the agent''s store; the default store `KeychainSecretStore.loginKeychain(for:)` uses the dotfolder name. The registry refuses a server name with `.` (isValidName), and `SecretItemName.mcpServerOwnItem` gives no own item for such a name (settings path only). The tunnel marks an `mcpServers` call as a person write (`GraphQLTunnel.personMarked`); the `settings` endpoint marks it from its viewer. Tests: new `AppWrittenMCPSecretTests` (tunnel userDevice vs endpoint with viewer nil, both routes, record + resolve) and `SecretItemNameAppAPITests` (a file with no `@testable` import: the compile is the RED of the public change).'
  timestamp: 2026-12-10T13:31:17.896947+00:00
- actor: claude-code
  id: 01m9g3aqpphdp66697jqvfr8tf
  text: |-
    ### implement — changed
    - evidence: RED `/tmp/sah-build-remote swift test --filter 'AppWrittenMCPSecret|SecretItemNameAppAPI'`: build failed with only `SecretItemNameAppAPITests.swift:19:57: 'mcpServer' is inaccessible due to 'internal' protection level`. GREEN `/tmp/sah-build-remote swift test --filter 'SecretItemOwnership|SecretAddress|MCPServer|SettingsMCP|AppWrittenMCPSecret|SecretItemNameAppAPI'`: exit 0, "Test run with 138 tests in 21 suites passed"; the 10 new cases (4 tests x 2 routes, 1 test x 2 keys) pass. Files: Sources/FoundationModelsACPAgent/Configuration/SecretItemName.swift, Tests/FoundationModelsACPAgentTests/AppWrittenMCPSecretTests.swift, Tests/FoundationModelsACPAgentTests/SecretItemNameAppAPITests.swift.
    - note: the behavior tests passed at their first run: they prove that the present code already handles the app-written item (the task asked for proof, not a change). The no-viewer cases are the control that shows the tests can fail.
    - next: review
  timestamp: 2026-12-10T13:47:20.150211+00:00
- actor: claude-code
  id: 01m9g3b1pvqdedxcgwy97hpfwx
  text: |-
    ### commit — changed
    - evidence: 5205e7d36fb1d48f65f1e10791c1839110595e7d on lane/mcp-item-name, pushed to origin. Not merged.
    - next: review
  timestamp: 2026-12-10T13:47:30.395354+00:00
position_column: done
position_ordinal: ffffffffc780
title: SecretItemName.mcpServer public for the app's own Keychain write (D100 d)
---
D100 (d): "No secret value goes through the endpoint or the tool". The app writes the Keychain item of an MCP server header or env value itself (as it does for web keys with `SecretItemName.webAPIKey`) and sends only the `keychain:<name>` reference through `mcpServers` or `settings`.

- [x] Make `SecretItemName.mcpServer(_:_:)` public, with a doc comment for the app: the item name to write, in the Keychain service of the agent's secret store (`KeychainSecretStore.service`; `KeychainSecretStore.loginKeychain(for:)` for the default store). `MCPSecretKey` is already public in Multitool.
- [x] Test: the item is in the secret store under `SecretItemName.mcpServer(server, key)`; a person (viewer of a device of the user) adds the server with only the reference through the `mcpServers` endpoint (tunnel) and through the `settings` endpoint: the write records the address and the next load resolves the secret.
- [x] Test: the same write with no viewer (a model) records nothing and does not resolve.
- [x] Run `--filter 'SecretItemOwnership|SecretAddress|MCPServer|SettingsMCP|AppWrittenMCPSecret'` remotely.
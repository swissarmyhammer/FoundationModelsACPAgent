// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

/// The name of this package, its library product, and its library target.
private let packageName = "FoundationModelsACPAgent"

/// The builtin configuration file, a resource of the library target, by its
/// path under the target directory. `ConfigurationLoader` reads it as layer 1
/// of the configuration stack through `Bundle.module`. SwiftPM copies the
/// resource bundle beside each product that links the library, thus the
/// `acp-agent` binary finds it as the unit tests do.
private let builtinConfigurationResource = "Resources/builtin.config.yaml"

/// The fixture marketplace of the model profiles, a resource of the shared
/// test-support target: a local folder whose `profiles` folder holds
/// `large.yaml`, `medium.yaml` and `small.yaml` (D226). The library has no
/// compiled profile: the default profiles are in the `profiles` folder of the
/// skills marketplace. A test reads them from this folder as a `file://`
/// marketplace, through `ProfileMarketplaceFixture`, and uses no network.
private let profileMarketplaceFixtureResource = "Resources/ProfileMarketplace"

/// The name of the unit test target, under `Tests/`.
private let testTargetName = "\(packageName)Tests"

/// The name of the shared test-support target and of its library product,
/// under `Tests/`.
///
/// A library target, and not a second test target: the nested
/// `IntegrationTests` package (the second of the two test levels, and the org
/// test contract's Shape 2) reaches this code as a product, and a package
/// cannot depend on another package's test target. Router publishes
/// `FoundationModelsRouterTestSupport` the same way, from the same place
/// under `Tests/`.
private let testSupportTargetName = "\(packageName)TestSupport"

/// The name of the test-support target and library product of the judge that matches no
/// rule (`NoMatchRuleJudgeModel`), under `Tests/`.
///
/// A product of its own, apart from the library and from `testSupportTargetName`: the library
/// does not depend on it, so a Release binary that links the library holds no judge that turns
/// the rules off. Only test targets, the test-only binary `stubAgentExecutableName` and the
/// UI-test target of an app link it. It depends on
/// FoundationModels only, so the UI-test target of an app links it where it cannot link the
/// test support. The test support depends on it and re-exports it, because `composeStubAgent`
/// and `makeStubAgent` give the judge by default.
private let testJudgeTargetName = "\(packageName)TestJudge"

/// The base URL of the packages under the swissarmyhammer GitHub organization.
///
/// Each family sibling is a remote dependency on its `main` branch, never a
/// local `path:` one. That is the family convention: the shared CI workflow
/// checks out one repository only, and a path dependency would not exist
/// there. A remote reference also keeps SwiftPM's "Conflicting identity"
/// warning away, because one package reached by path here and by URL from
/// another node of the graph is what that warning reports.
private let swissArmyHammerOrgURL = "git@github.com:swissarmyhammer/"

/// The branch each family sibling is tracked on.
///
/// A branch and not a version: Multitool has no semver tags, and Skills
/// publishes none either, so a `from:` requirement does not resolve. A branch
/// carries no compatible-range promise; `Package.resolved` pins one revision
/// of it until `swift package update` moves it.
private let mainBranch = "main"

/// The ACP wire: the generated types, the role protocols, the
/// connections, and the ndJSON framing. It has zero dependencies.
private let wireDependencyName = "FoundationModelsACP"

/// The Markdown renderer of the session updates, a second product of
/// `wireDependencyName` (D202). The library target renders the export of a
/// session with it, and the test target compares an export with it.
private let markdownProduct = makeWireProduct(name: "ACPMarkdown")

/// The readers of the session files of other agents (Claude Code and Codex), a
/// third product of `wireDependencyName` (D209). The library target lists
/// and imports their sessions with it (`AgentSessionImporter`), the CLI names
/// its import roots by `ImportSourceAgent`, and the test targets give
/// fixture roots by the same type.
private let importProduct = makeWireProduct(name: "ACPImport")

/// The runtime: self-folding, token-metered, event-streaming, recorded
/// sessions. This package owns what the runtime does not: file I/O, the
/// dotfolders, the command registry, the tool roster and the ACP `Agent`
/// conformance.
private let routerDependencyName = "FoundationModelsRouter"

/// The dotfolder stack, the template engine, and the operation-event
/// vocabulary (`OperationEvent`, `OperationOutcome`), which Router re-exports.
private let extrasDependencyName = "FoundationModelsExtras"

/// The operation tools of Extras: `OperationTool` and the `@Operation` macro.
/// The library target makes the `models` tool (`ModelsTool`) with it, and the
/// unit test target reads its operations. Each tool package of the family
/// links the same product.
private let operationsProduct = Target.Dependency.product(
    name: "Operations", package: extrasDependencyName)

/// The marketplaces package: the sources, the registry, the store and the git
/// transport of the marketplaces that give skills, agents and profiles, and the
/// `marketplaces` tool and endpoint over the list of the host. Skills
/// and Agents declare it from the same URL and the same branch, so the package
/// identity stays one and this declaration adds no checkout.
private let marketplacesDependencyName = "FoundationModelsMarketplaces"

/// The engine product of `marketplacesDependencyName`, the module
/// `Marketplace`, a second product beside the product with the name of the
/// package.
private let marketplaceEngineProduct = Target.Dependency.product(
    name: "Marketplace", package: marketplacesDependencyName)

/// libgit2, the C library under the git marketplaces of
/// `marketplacesDependencyName`. The agent links it for one call only: the C
/// shim target `gitConfigIsolationTargetName` stops libgit2 from reading the
/// git config of the user and of the system. The version is the exact pin of
/// `marketplacesDependencyName`, thus the build has one copy of libgit2.
private let libgit2PackageURL = "https://github.com/danielctull-forks/swift-libgit2.git"

/// The exact version of `libgit2PackageURL`: the pin of
/// `marketplacesDependencyName`.
private let libgit2Version: Version = "1.9.7"

/// The Jinja renderer of the chat templates: the renderer that the MLX
/// path of the models uses (through swift-transformers). The test support
/// renders the model input of a session with the real chat template of a
/// model family (`ChatTemplateRenderer`), so a test sees the errors of the
/// template, such as "System message must be at the beginning.".
private let jinjaPackageURL = "https://github.com/huggingface/swift-jinja.git"

/// The lowest version of `jinjaPackageURL`: the version that the graph
/// resolves now.
private let jinjaVersionFloor: Version = "3.2.0"

/// The `Jinja` product of `jinjaPackageURL`.
private let jinjaProduct: Target.Dependency = .product(name: "Jinja", package: "swift-jinja")

/// The llama.cpp backend of a GGUF model. Router reaches it on the same
/// branch. The test support renders a transcript with the jinja engine of
/// llama.cpp through its tokenizer (`LlamaCppChatTemplateRenderer`).
private let llamaCppDependencyName = "FoundationModelsLlamaCpp"

/// The package of the vocab-only GGUF files and the real chat templates of
/// llama.cpp (`LlamaCppTestFixtures`). Router reaches it on the same branch.
private let llamaCppSwiftPackageName = "llama-cpp-swift"

/// The fixtures product of `llamaCppSwiftPackageName`.
private let llamaCppFixturesProduct: Target.Dependency = .product(
    name: "LlamaCppTestFixtures", package: llamaCppSwiftPackageName)

/// The folder of the real chat templates in the test support target: one
/// `.jinja` file for each model family (`ChatTemplateRenderer.Family`).
private let chatTemplatesResource = "Resources/ChatTemplates"

/// The C shim that calls the variadic `git_libgit2_opts` of libgit2, which
/// Swift cannot call.
private let gitConfigIsolationTargetName = "CGitConfigIsolation"

/// The consolidated tool surface: the files, shell and mcp
/// capabilities behind one code-mode tool. The former FileTool, Shelltool
/// and MCP packages dissolved into it, so none of the three is declared here.
private let multitoolDependencyName = "FoundationModelsMultitool"

/// The hook vocabulary of the family: the hook events, the `HookDispatcher`
/// that Router sends them to, and the workspace snapshots (`SnapshotStore`,
/// `SnapshotHook`). The composition makes one dispatcher and one store, and
/// gives the store to the Multitool `snapshots` capability too.
private let hooksDependencyName = "FoundationModelsHooks"

/// The stand-alone skills package. It gives a plain
/// `FoundationModels.Tool`. It is NOT a Multitool capability, so a skill loads
/// in one request/response and not through the async code-mode lane.
private let skillsDependencyName = "FoundationModelsSkills"

/// The rules package: the rule files of the user, the agent and the
/// project, and their `rules` GraphQL endpoint (`RulesGraph`). The agent
/// holds one `RuleRegistry` for the process, and each session surface gives
/// the endpoint of its `RuleBook` to the GraphQL tunnel, so a client can
/// list, add, change, disable and remove the rule files. Nothing checks an
/// action against the rules yet: the check point of `runCode` is ACPA-2.
private let rulesDependencyName = "FoundationModelsRules"

/// The sub-agents package: the agent registry over `agents/<name>/AGENT.md`
/// folders, the runner, and the `agents` tool. The tool is a plain
/// `FoundationModels.Tool`. It is NOT a Multitool capability, the same as the
/// `skills` tool: a `start agent` call waits for its run in the settle period
/// of the session, and a second background point inside `runCode` must not
/// wrap it.
private let agentsDependencyName = "FoundationModelsAgents"

/// The code context package: the indexed symbol, call graph and language
/// server operations of one workspace. It gives one `code` tool, which the
/// tool catalog mounts in Multitool under the noun `code` with the GraphQL
/// group `code`.
private let codeContextDependencyName = "FoundationModelsCodeContext"

/// The kanban package: the board of a session folder as a GraphQL endpoint
/// (`KanbanGraph`) and as a tool (`KanbanTool`). Only the Kanban adapter
/// target links it, so the library stays free of it: the library gives a
/// seam (`SessionToolFactory`), and the adapter fills it.
private let kanbanDependencyName = "FoundationModelsKanban"

/// The adapters over `KanbanHost`: the boards part of the content catalog
/// (D214, part 3), `KanbanBoardContentSource`, and the `kanban` tool of each
/// session, `KanbanOperationTool.sessionToolFactory`. A product of its own,
/// so that the `acp-agent` executable and a host app (Testudo) give the same
/// adapters to `useBoardContentSource(_:)` and to
/// `ComposedAgent.compose(..., sessionToolFactories:)`, and the library stays
/// free of Kanban.
private let kanbanAdapterTargetName = "\(packageName)Kanban"

/// The ranker package: the selection tier and the text-embedding protocol
/// under `searchTools` and the code context. The tool catalog builds the
/// `searchTools` selection tier itself — a `SelectionConfig` over guided
/// sessions of the flash slot, with the id grammar of `SelectionTier` — so
/// the library names Ranker types. The URL is the one CodeContext declares,
/// so the package identity stays one.
private let rankerDependencyName = "FoundationModelsRanker"

/// The metadata registry: `SearchableMetadata` and `MetadataSearcher`, the
/// one engine of the transcript search (D207). The `TranscriptSearchIndex`
/// gives its chunk items and its session items to one searcher in the
/// `.retrieval` mode, and the BM25, trigram and cosine signals of the
/// registry decide the matches and their order. Multitool and Kanban
/// declare it from the same URL and the same branch, so the package
/// identity stays one and this declaration adds no checkout.
private let metadataRegistryDependencyName = "FoundationModelsMetadataRegistry"

/// The Mac cluster package: `ClusterMode`, `ClusterOptions`, `WorkerSource`
/// and `ClusterReport`. Router takes a mode and options in its init and does
/// not re-export the package, thus the library names its types itself: the
/// `cluster:` section of `config.yaml` makes them, and the `doctor` command
/// shows the report of the router. Router declares it from the same URL and
/// the same branch, so the package identity stays one and this declaration
/// adds no checkout.
private let clusterDependencyName = "FoundationModelsCluster"

/// The one folder watcher of the host (decision of the user, 2026-12-07): the
/// agent makes ONE `FolderWatcher` and gives it to each package that watches
/// folders (the rule registry, the skills registry).
private let folderWatchDependencyName = "FolderWatch"

/// The Client role: the driver of every test level above a plain unit test.
/// Do not write a test client.
///
/// The test target alone links it. The library target never does. The client
/// depends on the wire and Extras only, so no cycle is possible.
private let clientDependencyName = "FoundationModelsACPClient"

/// The name of the agent CLI (cli-plan.md §2, §5): the product, AND the
/// tier-3 stdio fixture — `acp-agent acp` serves ACP over stdio. The
/// nested `IntegrationTests` package declares this product, so SwiftPM
/// builds the binary into the products directory where
/// `StdioContractTests` spawns it.
private let agentExecutableName = "acp-agent"

/// The target of the entry point of the shipped `agentExecutableName`
/// binary: one file that starts the command tree with the live model. The
/// command tree itself stands in the library target `agentExecutableName`,
/// so a second entry point can start the same tree over the stub model.
private let agentLauncherTargetName = "acp-agent-launcher"

/// The name of the test-only stub agent binary: the same command tree as
/// `agentExecutableName`, started over the deterministic stub model of the
/// library. The nested `IntegrationTests` package spawns it where a test
/// needs a model that is deterministic across a process boundary. The shipped
/// binary reads no environment variable to switch to a stub; the choice is
/// the executable.
private let stubAgentExecutableName = "acp-agent-stub"

/// The one-shot client CLI example, in the shape of `claude --print`: send
/// one prompt, run the turn, print the answer, exit. It links ONLY the client
/// package and the wire — never this package's library — so every byte
/// crosses ACP into the spawned `agentExecutableName` process. The
/// nested `IntegrationTests` package declares this product too, so
/// `ClientServerTests` runs the built binary.
private let printExecutableName = "acp-print"

/// The command-line parser of the agent CLI (cli-plan.md §5.1). Extras
/// already declares this package from the same floor, so it stands in
/// `Package.resolved` and this declaration adds no checkout. The manifest
/// names it directly because the CLI wants the parser alone, and not the
/// `Operations` fusion machinery that re-exports it.
private let argumentParserPackage = "swift-argument-parser"

/// The version floor of `argumentParserPackage`, matching Extras.
private let argumentParserVersionFloor: Version = "1.8.0"

/// The one product of `argumentParserPackage` the agent CLI and its
/// parse suite link.
private let argumentParserProduct = Target.Dependency.product(
    name: "ArgumentParser", package: argumentParserPackage)

/// The tracing API package: the `Tracer` protocol and the span API. It is an
/// abstraction and not an exporter. Router already declares it, so it stands
/// in `Package.resolved` and this declaration adds no checkout.
private let tracingPackage = "swift-distributed-tracing"

/// The version floor of `tracingPackage`. Version 1.6.0 is the first version
/// that has `InstrumentationContext`, the new name of the deprecated
/// `ServiceContext`. This floor is higher than the floor of Router and
/// Extras (1.5.0).
private let tracingVersionFloor: Version = "1.6.0"

/// The logging API package: `Logging.Logger` and its metadata. Router
/// already declares it from the same floor.
private let loggingPackage = "swift-log"

/// The version floor of `loggingPackage`, matching Router and Extras.
private let loggingVersionFloor: Version = "1.15.1"

/// The metrics API package: the counter, the timer and the gauge API.
private let metricsPackage = "swift-metrics"

/// The version floor of `metricsPackage`, matching Extras.
private let metricsVersionFloor: Version = "2.11.0"

/// The Hugging Face Hub client package. Its `TokenProvider` is in the public
/// API of the library: a host gives one provider to
/// `ComposedAgent.compose(...)`, and the live router sends its token on each
/// download and on each sizing request (task ^4avf24e). Router and Extras
/// declare it from the same URL and the same floor, so the package identity
/// stays one and this declaration adds no checkout.
private let huggingFacePackage = "swift-huggingface"

/// The URL of `huggingFacePackage`, the exact URL Router and Extras declare.
private let huggingFacePackageURL = "https://github.com/huggingface/\(huggingFacePackage)"

/// The version floor of `huggingFacePackage`, matching Router and Extras.
private let huggingFaceVersionFloor: Version = "0.9.0"

/// The product of `huggingFacePackage` that declares `TokenProvider`. The
/// library target links it, and so does the unit test target, which gives a
/// provider to the composition and reads its token back.
private let huggingFaceProduct = Target.Dependency.product(name: "HuggingFace", package: huggingFacePackage)

/// The one product of `loggingPackage`. The library target links it with the
/// other telemetry APIs, and the agent CLI links it to bootstrap
/// `LoggingSystem`.
private let loggingProduct = Target.Dependency.product(name: "Logging", package: loggingPackage)

/// The span API product of `tracingPackage`. The library target links it with
/// the other telemetry APIs, the test support links it for the tracer of the
/// stub agent, and the request tracing suite links it to read the kind and the
/// attributes of a span.
private let tracingProduct = Target.Dependency.product(name: "Tracing", package: tracingPackage)

/// The in-memory tracer product of `tracingPackage`. Only the unit test target
/// links it: the request tracing suite reads the trace id, the span id and the
/// parent span id of each span that a `TelemetryCapture` keeps.
private let inMemoryTracingProduct = Target.Dependency.product(
    name: "InMemoryTracing", package: tracingPackage)

/// The telemetry API products the library target links (the approved
/// OpenTelemetry design, items 1 and 3).
///
/// A library links only the APIs. An application bootstraps the backend, and
/// until it does so each API is a no-op.
///
/// No target of this package links an exporter at this time. The `acp-agent`
/// executable bootstraps a stderr log handler, and with
/// `acp --telemetry-file` it also bootstraps its own JSON lines handler,
/// tracer and metrics factory over one file. Without that flag tracing and
/// metrics stay no-op. `swift-otel` was removed because of a SwiftPM 6.4 defect,
/// swiftlang/swift-package-manager#10397: `swift package update` loses the
/// traits that the root manifest sets on a dependency. When the toolchain is
/// 6.4.1 or later, the `acp-agent` executable can declare `swift-otel` with
/// the `OTLPHTTP` trait and bootstrap it.
private let telemetryAPIProducts: [Target.Dependency] = [
    tracingProduct,
    loggingProduct,
    .product(name: "Metrics", package: metricsPackage),
]

/// The GitHub organization of the Apple open-source packages.
private let appleOrganization = "apple"

/// The GitHub organization of the GraphQL engine and the schema builder.
private let graphQLSwiftOrganization = "GraphQLSwift"

/// Makes the `.package(url:from:)` dependency of a package hosted under a
/// GitHub organization.
///
/// - Parameters:
///   - organization: The GitHub organization that hosts the repository.
///   - name: The package name, which is also the repository name.
///   - floor: The lowest version the package resolves to.
/// - Returns: The package dependency.
private func makeGitHubPackage(organization: String, name: String, from floor: Version) -> Package.Dependency {
    .package(url: "https://github.com/\(organization)/\(name).git", from: floor)
}

/// The GraphQL engine: the parser, the validator and the executor. The
/// `settings` endpoint (ACPA-17, D75) runs on it through the GraphQL toolkit
/// of Extras. Extras does not re-export it, and a target can link only a
/// product of a package that its own manifest declares, thus this manifest
/// declares it. The URL is the URL of Extras, so the package identity stays
/// one, and `Package.resolved` holds one copy.
private let graphQLPackage = "GraphQL"

/// The version floor of `graphQLPackage`, matching Extras.
private let graphQLVersionFloor: Version = "4.3.0"

/// The schema builder of the `settings` endpoint. It makes the GraphQL
/// schema from Swift types. Extras declares it from the same URL.
private let graphitiPackage = "Graphiti"

/// The version floor of `graphitiPackage`, matching Extras.
private let graphitiVersionFloor: Version = "3.1.0"

/// The package of the ordered dictionary that a GraphQL `Map` object holds.
/// The `settings` endpoint makes a `JSON` value of a settings tree with it.
/// Extras declares it from the same URL.
private let collectionsPackage = "swift-collections"

/// The version floor of `collectionsPackage`, matching Extras.
private let collectionsVersionFloor: Version = "1.0.0"

/// The products of the GraphQL engine that the library target and the test
/// target link: the engine, the schema builder and the ordered dictionary of
/// a `Map`.
private let graphQLProducts: [Target.Dependency] = [
    .product(name: graphQLPackage, package: graphQLPackage),
    .product(name: graphitiPackage, package: graphitiPackage),
    .product(name: "OrderedCollections", package: collectionsPackage),
]

/// The terminal design system of the agent CLI (cli-plan.md §5.2): one
/// package in place of a spinner library, a progress library, a table
/// library and a color library. `TerminalRenderer.swift` is the only
/// file that imports it, so a later swap costs one file.
private let nooraPackage = "Noora"

/// The pinned version of `nooraPackage`.
///
/// An exact version, and not a range: the client package pins the same
/// string, and two CLIs of one family must draw the same way. 0.57.0 is
/// the newest release, and it builds here — its floor is macOS 13 with
/// swift-tools-version 5.8.1, and its swift-argument-parser and
/// swift-log requirements sit inside the ranges this graph already
/// resolves.
private let nooraVersion: Version = "0.57.0"

/// The one product of `nooraPackage` the agent CLI links.
private let nooraProduct = Target.Dependency.product(name: nooraPackage, package: nooraPackage)

/// The test metrics product of `metricsPackage`. Only the unit test target
/// links it: the agent metrics suite reads the values of each metric from the
/// `TestMetrics` factory of a `TelemetryCapture`.
private let metricsTestKitProduct = Target.Dependency.product(
    name: "MetricsTestKit", package: metricsPackage)

/// The telemetry test helper of Extras: `TelemetryCapture`, which gives the
/// code under test an in-memory tracer, log handler and metrics factory, and
/// which bootstraps the logging system one time for each process. Only the
/// unit test target links it. A test process that links it must not call
/// `LoggingSystem.bootstrap`, `InstrumentationSystem.bootstrap` or
/// `MetricsSystem.bootstrap` itself.
private let telemetryTestSupportProduct = Target.Dependency.product(
    name: "TelemetryTestSupport", package: extrasDependencyName)

/// The test support of Router: `StubURLProtocol` and `RequestRecorder`, which
/// the token suite uses to stub the network of the live router. Only the unit
/// test target links it. `HookLayeredLLMContainer` is not here: it is in the
/// main Router target.
private let routerTestSupportProduct = Target.Dependency.product(
    name: "\(routerDependencyName)TestSupport", package: routerDependencyName)

/// The MCP swift-sdk, reached through the organization fork
/// `https://github.com/swissarmyhammer/swift-sdk` — the exact URL Multitool
/// declares, because a second URL for the same package identity makes the
/// resolve fail. Do not also depend on `modelcontextprotocol/swift-sdk`. The
/// MCP composition names the sdk's
/// `HTTPClientTransport` for the http transport of a composed server.
private let mcpSDKPackage = "swift-sdk"

/// The one product of `mcpSDKPackage` this package links.
private let mcpSDKProduct = Target.Dependency.product(name: "MCP", package: mcpSDKPackage)

/// The test-support products of Multitool: the `MCPTestServer`
/// scripted-server library, and the `mcp-test-server` stdio executable the
/// MCP composition suite spawns. The executable is a product dependency so
/// `swift test` builds it into the products directory beside the test
/// bundle, where `BuiltProductLocator` finds it.
private let multitoolTestProducts: [Target.Dependency] = [
    .product(name: "MCPTestServer", package: multitoolDependencyName),
    .product(name: "mcp-test-server", package: multitoolDependencyName),
]

/// The family packages the library target depends on.
///
/// Router and Extras are declared by name, and not reached through Multitool:
/// Multitool has no `@_exported import`, so its dependencies do not come for
/// free. Only this package names the tool packages; the runtime never does,
/// and no cycle is possible, because no tool package depends on this
/// package. The MCP composition names `MCP.Transport` types for
/// its http path, so `mcpSDKPackage` declares the sdk as well.
private let familyDependencyNames = [
    wireDependencyName,
    routerDependencyName,
    extrasDependencyName,
    multitoolDependencyName,
    hooksDependencyName,
    marketplacesDependencyName,
    skillsDependencyName,
    rulesDependencyName,
    agentsDependencyName,
    codeContextDependencyName,
    rankerDependencyName,
    metadataRegistryDependencyName,
    clusterDependencyName,
    folderWatchDependencyName,
]

/// The family packages that this lane tracks on a branch that is not
/// `mainBranch`, by name.
///
/// Rules tracks `step5-rules-tool` (96cd31d6d0b10e44de1e600da9c8be69aeff5d28,
/// card ^4gj3a0j): there `RulesTool` is no longer a model tool. That branch
/// merges into the `main` of Rules at the release of step 5, and then this
/// entry goes. A package that another family package requires on `main`
/// (CodeContext, Marketplaces) cannot have an entry here: SwiftPM refuses two
/// different branch requirements of one package. Such a package has its
/// step-5 commit only as the revision of its `main` pin in `Package.resolved`.
private let releaseBranches = [rulesDependencyName: "step5-rules-tool"]

/// Makes the `.package(url:branch:)` dependency of a family package hosted
/// under `swissArmyHammerOrgURL`, tracking its entry in `releaseBranches`,
/// else `mainBranch`.
private func makeFamilyPackage(name: String) -> Package.Dependency {
    .package(
        url: "\(swissArmyHammerOrgURL)\(name).git", branch: releaseBranches[name] ?? mainBranch)
}

/// Makes the product dependency of a family package. Each family package
/// ships one library product with the package's own name.
private func makeFamilyProduct(name: String) -> Target.Dependency {
    .product(name: name, package: name)
}

/// Makes the dependency on one more library product of `wireDependencyName`.
/// The wire package ships products in addition to the product with its own
/// name, for example `markdownProduct` and `importProduct`.
private func makeWireProduct(name: String) -> Target.Dependency {
    .product(name: name, package: wireDependencyName)
}

/// The library products of `familyDependencyNames` and the marketplace engine,
/// linked by the library target and by the test target. The test target
/// imports each module directly, so it declares each product it imports.
private let familyProducts =
    familyDependencyNames.map(makeFamilyProduct(name:)) + [marketplaceEngineProduct]

/// SwiftPM manifest for FoundationModelsACPAgent.
///
/// The composed agent: `AgentConfiguration` over the dotfolder
/// stack, the tool roster, the slash-command registry, and `RoutedACPAgent`,
/// the ACP `Agent` conformance over Router sessions.
let package = Package(
    name: packageName,
    // macOS only, matching the family. Router's floor is macOS 27 /
    // FoundationModels v2. Every sibling manifest — Extras, Router, Multitool
    // and Skills — declares the string form `.macOS("27.0")`, because `.v27`
    // needs PackageDescription 6.4 and these manifests are tools-version 6.2.
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .library(name: packageName, targets: [packageName]),
        // The boards adapter over `KanbanHost` — see `kanbanAdapterTargetName`.
        .library(name: kanbanAdapterTargetName, targets: [kanbanAdapterTargetName]),
        // The agent CLI, published so `swift run acp-agent` and the
        // tier-3 spawn name one binary — see `agentExecutableName`.
        .executable(name: agentExecutableName, targets: [agentLauncherTargetName]),
        // The test-only stub agent, published so the nested
        // `IntegrationTests` package spawns it — see
        // `stubAgentExecutableName`.
        .executable(name: stubAgentExecutableName, targets: [stubAgentExecutableName]),
        // The one-shot client CLI, published so `swift run acp-print` and
        // the tier-3 run name one binary — see `printExecutableName`.
        .executable(name: printExecutableName, targets: [printExecutableName]),
        // The shared test support, published so the nested `IntegrationTests`
        // package reaches it — see `testSupportTargetName`.
        .library(name: testSupportTargetName, targets: [testSupportTargetName]),
        // The judge that matches no rule, for test code only — see `testJudgeTargetName`.
        .library(name: testJudgeTargetName, targets: [testJudgeTargetName]),
    ],
    dependencies: familyDependencyNames.map(makeFamilyPackage(name:)) + [
        makeFamilyPackage(name: clientDependencyName),
        makeFamilyPackage(name: kanbanDependencyName),
        // The sdk fork, by the same URL Multitool declares — see
        // `mcpSDKPackage`.
        .package(url: "https://github.com/swissarmyhammer/\(mcpSDKPackage).git", branch: mainBranch),
        // The parser of the agent CLI — see `argumentParserPackage`.
        makeGitHubPackage(
            organization: appleOrganization, name: argumentParserPackage, from: argumentParserVersionFloor),
        // The telemetry APIs of the library — see `telemetryAPIProducts`.
        makeGitHubPackage(organization: appleOrganization, name: tracingPackage, from: tracingVersionFloor),
        makeGitHubPackage(organization: appleOrganization, name: loggingPackage, from: loggingVersionFloor),
        makeGitHubPackage(organization: appleOrganization, name: metricsPackage, from: metricsVersionFloor),
        // The Hub client of the token provider — see `huggingFacePackage`.
        .package(url: huggingFacePackageURL, from: huggingFaceVersionFloor),
        // The GraphQL engine of the `settings` endpoint — see
        // `graphQLProducts`.
        makeGitHubPackage(organization: graphQLSwiftOrganization, name: graphQLPackage, from: graphQLVersionFloor),
        makeGitHubPackage(
            organization: graphQLSwiftOrganization, name: graphitiPackage, from: graphitiVersionFloor),
        makeGitHubPackage(organization: appleOrganization, name: collectionsPackage, from: collectionsVersionFloor),
        // The terminal design system of the agent CLI — see
        // `nooraPackage` and `nooraVersion`.
        .package(url: "https://github.com/tuist/\(nooraPackage).git", exact: nooraVersion),
        .package(url: libgit2PackageURL, exact: libgit2Version),
        .package(url: jinjaPackageURL, from: jinjaVersionFloor),
        makeFamilyPackage(name: llamaCppDependencyName),
        makeFamilyPackage(name: llamaCppSwiftPackageName),
    ],
    targets: [
        .target(
            name: packageName,
            dependencies: familyProducts
                + [operationsProduct, mcpSDKProduct, huggingFaceProduct, markdownProduct, importProduct]
                + telemetryAPIProducts + graphQLProducts + [.target(name: gitConfigIsolationTargetName)],
            // The builtin configuration — see `builtinConfigurationResource`.
            resources: [.copy(builtinConfigurationResource)]
        ),
        // The git config isolation of libgit2 — see `gitConfigIsolationTargetName`.
        .target(
            name: gitConfigIsolationTargetName,
            dependencies: [.product(name: "libgit2", package: "swift-libgit2")],
            path: "Sources/\(gitConfigIsolationTargetName)"
        ),
        // The agent CLI (cli-plan.md §5, §8): the ArgumentParser subcommand
        // tree over `AgentComposition`. A library target, so the entry point
        // of the shipped binary and the entry point of the stub binary start
        // one tree — see `agentLauncherTargetName`. It links
        // the library, the wire and Router directly for what it imports,
        // and the client package and the parser (cli-plan.md §8). Router
        // gives the real model path: `LiveModelLoader()` loads each model
        // through the Extras `MLXModelLoader`, so this target links no MLX
        // or Hugging Face product of its own. The deterministic
        // path of the stub binary is the library's own
        // `EchoModel`, never the test support: that target links the
        // `Testing` framework, and a product that carried it would not
        // start outside a test host. It bootstraps the telemetry backend
        // in `AcpAgentCommand.launch(modelChoice:stubRuleJudge:)`, so it
        // links all three telemetry APIs,
        // and links no telemetry exporter — see `telemetryAPIProducts`. It
        // links Extras for `SpanIdentity`, the W3C `traceparent` format the
        // tracer of `acp --telemetry-file` injects and extracts.
        // The boards adapter over `KanbanHost` — see `kanbanAdapterTargetName`.
        .target(
            name: kanbanAdapterTargetName,
            dependencies: [
                .target(name: packageName),
                makeFamilyProduct(name: kanbanDependencyName),
                makeFamilyProduct(name: extrasDependencyName),
            ],
            path: "Sources/\(kanbanAdapterTargetName)"
        ),
        .target(
            name: agentExecutableName,
            dependencies: [
                .target(name: packageName),
                .target(name: kanbanAdapterTargetName),
                makeFamilyProduct(name: wireDependencyName),
                makeFamilyProduct(name: routerDependencyName),
                makeFamilyProduct(name: extrasDependencyName),
                makeFamilyProduct(name: clientDependencyName),
                makeFamilyProduct(name: kanbanDependencyName),
                importProduct,
                argumentParserProduct,
                nooraProduct,
            ] + telemetryAPIProducts,
            path: "Sources/\(agentExecutableName)"
        ),
        // The entry point of the shipped `acp-agent` binary: it starts the
        // command tree with the live model, and holds nothing else.
        .executableTarget(
            name: agentLauncherTargetName,
            dependencies: [.target(name: agentExecutableName)],
            path: "Sources/\(agentLauncherTargetName)"
        ),
        // The entry point of the test-only stub binary — see
        // `stubAgentExecutableName`. It reads the path of the chunk gate and
        // the path of the script of the stub model out of its environment,
        // and starts the command tree over the stub model. It links the judge
        // that matches no rule — see `testJudgeTargetName` — because the stub
        // model cannot judge.
        .executableTarget(
            name: stubAgentExecutableName,
            dependencies: [.target(name: agentExecutableName), .target(name: testJudgeTargetName)],
            path: "Tests/\(stubAgentExecutableName)"
        ),
        // The one-shot client CLI. It links ONLY the client package and
        // the wire — see `printExecutableName` — so every byte reaches the
        // agent over ACP. A back-door import would break the interop proof.
        .executableTarget(
            name: printExecutableName,
            dependencies: [
                makeFamilyProduct(name: clientDependencyName),
                makeFamilyProduct(name: wireDependencyName),
            ],
            path: "Examples/\(printExecutableName)"
        ),
        // The judge that matches no rule — see `testJudgeTargetName`.
        .target(
            name: testJudgeTargetName,
            path: "Tests/\(testJudgeTargetName)"
        ),
        // The shared test support: the in-process
        // agent-and-client harness, the scripted model, the stub profile
        // fixtures, the built-product locator, and the assertion helpers.
        // A library target, so the nested `IntegrationTests` package
        // reaches it as a product — see `testSupportTargetName`. It links
        // the span API, because the stub agent factory takes the tracer of
        // the Router sessions.
        .target(
            name: testSupportTargetName,
            dependencies: [
                .target(name: packageName),
                .target(name: testJudgeTargetName),
                makeFamilyProduct(name: clientDependencyName),
                tracingProduct,
                importProduct,
                jinjaProduct,
                makeFamilyProduct(name: llamaCppDependencyName),
                llamaCppFixturesProduct,
            ] + familyProducts,
            path: "Tests/\(testSupportTargetName)",
            // The fixture marketplace of the profiles — see
            // `profileMarketplaceFixtureResource` — and the real chat
            // templates — see `chatTemplatesResource`.
            resources: [.copy(profileMarketplaceFixtureResource), .copy(chatTemplatesResource)]
        ),
        // The unit suites. They link the shared test support — see
        // `testSupportTargetName` — the client driver — see
        // `clientDependencyName` — Multitool's test-support products —
        // see `multitoolTestProducts` — the MCP sdk, whose tool-result
        // content types the passthrough-map tests construct (ACP's
        // `ContentBlock` is MCP's) — and the agent CLI target with its
        // parser, so the parse and composition suites drive the command
        // tree in process. The telemetry suites also link the Extras
        // telemetry test helper — see
        // `telemetryTestSupportProduct` — swift-log, whose record types
        // they read, and the span API with the in-memory tracer, whose span
        // kinds and span ids they read — see `inMemoryTracingProduct` — and
        // the test metrics kit, whose metric values they read — see
        // `metricsTestKitProduct`. The token suite links the Router
        // test support, whose URL stub it uses — see
        // `routerTestSupportProduct`.
        // The `settings` endpoint suites give variables to the endpoint as
        // GraphQL `Map` values and read its schema — see `graphQLProducts`.
        // The token suite gives a `TokenProvider` to the live router and
        // reads its token back — see `huggingFaceProduct`.
        //
        // `acp-print` is NOT here: the suites that spawn a built binary or
        // load a real model live in the nested `IntegrationTests` package,
        // which declares what they need itself.
        .testTarget(
            name: testTargetName,
            dependencies: [
                .target(name: packageName),
                .target(name: testSupportTargetName),
                .target(name: testJudgeTargetName),
                .target(name: agentExecutableName),
                .target(name: kanbanAdapterTargetName),
                makeFamilyProduct(name: clientDependencyName),
                makeFamilyProduct(name: kanbanDependencyName),
                // The fake folder events of the one host watcher — see `folderWatchDependencyName`.
                .product(name: "\(folderWatchDependencyName)TestSupport", package: folderWatchDependencyName),
                argumentParserProduct,
                telemetryTestSupportProduct,
                routerTestSupportProduct,
                loggingProduct,
                tracingProduct,
                inMemoryTracingProduct,
                metricsTestKitProduct,
                huggingFaceProduct,
                operationsProduct,
            ]
                + familyProducts + multitoolTestProducts + [mcpSDKProduct, markdownProduct, importProduct]
                + graphQLProducts
        ),
    ]
)

// FoundationModelsRouter links llama.cpp through C++ modules, and a Swift
// target that imports a C++ module, directly or through a dependency, must
// build with C++ interoperability. Every target here reaches Router, so each
// non-plugin target takes the mode. `IntegrationTests/Package.swift` and
// `Benchmarks/Package.swift` hold the same loop: a change to this rule
// changes the three manifests together.
// sah:allow duplication SwiftPM builds each manifest alone and a manifest cannot import a shared Swift file, so the C++ interop loop of IntegrationTests/Package.swift is a known pair of this loop
for target in package.targets where target.type != .plugin {
    target.swiftSettings = (target.swiftSettings ?? []) + [.interoperabilityMode(.Cxx)]
}

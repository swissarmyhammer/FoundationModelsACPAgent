// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

/// The root package this one tests, reached by path.
private let rootPackageName = "FoundationModelsACPAgent"

/// The name of this package and of its one test target.
private let integrationTargetName = "\(rootPackageName)IntegrationTests"

/// The root package's shared test-support product: the
/// in-process harness, the scripted model, the stub profile fixtures, the
/// built-product locator, and the assertion helpers. The root unit target
/// links the same product, so the two sides cannot drift apart.
private let testSupportProductName = "\(rootPackageName)TestSupport"

/// The agent CLI executable of the root package (cli-plan.md §2). It is a
/// product dependency, so SwiftPM builds the binary into the products
/// directory beside this test bundle, where `BuiltProductLocator` finds it
/// and `StdioContractTests` spawns it in `acp` mode.
private let agentExecutableName = "acp-agent"

/// The test-only stub agent executable of the root package: the command tree
/// of `agentExecutableName` over the deterministic stub model. It is a
/// product dependency for the same reason as `agentExecutableName`. The suites
/// that need a model that is deterministic across a process boundary spawn
/// it, because the shipped binary reads no environment variable to switch to
/// a stub.
private let stubAgentExecutableName = "acp-agent-stub"

/// The one-shot client CLI example of the root package, declared
/// for the same reason as `agentExecutableName`: `ClientServerTests` runs
/// the built binary.
private let printExecutableName = "acp-print"

/// The base URL of the packages under the swissarmyhammer GitHub
/// organization, as the root manifest declares them.
private let swissArmyHammerOrgURL = "git@github.com:swissarmyhammer/"

/// The branch each family sibling is tracked on, as the root manifest
/// declares it.
private let mainBranch = "main"

/// The ACP wire. The suites here assert on wire types.
private let wireDependencyName = "FoundationModelsACP"

/// The readers of the session files of other agents, a product of the wire package.
private let importProductName = "ACPImport"

/// The Client role: the driver of the tests. The client package is a library
/// only, and it ships no binary, so the tests drive the agent with this
/// library, over the pipes of a spawned agent or in process.
private let clientDependencyName = "FoundationModelsACPClient"

/// The runtime. The skill trigger suite and the tool calling
/// suite build a live router over `LiveModelLoader()`, which loads each
/// model through the Extras `MLXModelLoader`. Router's test-support product
/// carries `MetalLibraryTestBootstrap`.
private let routerDependencyName = "FoundationModelsRouter"

/// SwiftPM manifest for the integration suites of FoundationModelsACPAgent.
///
/// This package exists so that `swift test` at the repository root runs the
/// unit suites and only the unit suites, as the org test contract asks. The
/// suites here spawn built binaries across a real process boundary, so they
/// run through `swift test --package-path IntegrationTests` and through the
/// shared CI workflow's integration job. No environment variable selects
/// them.
///
/// A failure here is a defect. Most suites use the stub model or none.
/// `StdioContractTests` drives the shipped profile choice (the largest
/// default profile that fits the Mac) through the live loader behind the
/// spawned binary. `SkillTriggerTests` proves that the shipped
/// standard model loads the skill that fits a task, and `ToolCallingTests`
/// proves that it writes a file and runs a shell command. Both decode
/// greedy, thus every run gives the same result.
let package = Package(
    name: integrationTargetName,
    platforms: [
        .macOS("27.0")
    ],
    dependencies: [
        .package(path: ".."),
        .package(url: "\(swissArmyHammerOrgURL)\(wireDependencyName).git", branch: mainBranch),
        .package(url: "\(swissArmyHammerOrgURL)\(clientDependencyName).git", branch: mainBranch),
        .package(url: "\(swissArmyHammerOrgURL)\(routerDependencyName).git", branch: mainBranch),
    ],
    targets: [
        .testTarget(
            name: integrationTargetName,
            dependencies: [
                .product(name: rootPackageName, package: rootPackageName),
                .product(name: testSupportProductName, package: rootPackageName),
                .product(name: agentExecutableName, package: rootPackageName),
                .product(name: stubAgentExecutableName, package: rootPackageName),
                .product(name: printExecutableName, package: rootPackageName),
                .product(name: wireDependencyName, package: wireDependencyName),
                .product(name: importProductName, package: wireDependencyName),
                .product(name: clientDependencyName, package: clientDependencyName),
                .product(name: routerDependencyName, package: routerDependencyName),
                .product(
                    name: "\(routerDependencyName)TestSupport", package: routerDependencyName),
            ],
            path: "Tests/\(integrationTargetName)"
        )
    ]
)

// FoundationModelsRouter links llama.cpp through C++ modules, and a Swift
// target that imports a C++ module, directly or through a dependency, must
// build with C++ interoperability. Every target here reaches Router, so each
// non-plugin target takes the mode. The root `Package.swift` and
// `Benchmarks/Package.swift` hold the same loop: a change to this rule
// changes the three manifests together.
// sah:allow duplication SwiftPM builds each manifest alone and a manifest cannot import a shared Swift file, so this loop is a known pair of the C++ interop loop of the root Package.swift
for target in package.targets where target.type != .plugin {
    target.swiftSettings = (target.swiftSettings ?? []) + [.interoperabilityMode(.Cxx)]
}

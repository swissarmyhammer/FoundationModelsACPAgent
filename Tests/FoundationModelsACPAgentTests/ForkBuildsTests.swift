import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The builds of the forks that the work of a session makes (``ForkBuilds``), and the wait for
/// the removal of the recording folder of a stopped fork (``FolderRemovalWait``).
@Suite struct ForkBuildsTests {
  /// The source of the builds of a test.
  private static let source = SessionId(rawValue: "source")

  /// A stop marks the builds of its session only, and gives the forks whose build reached its
  /// fork: only those can have a recording node.
  @Test func aStopMarksTheBuildsOfItsSessionAndGivesTheForksThatWereReached() {
    let builds = ForkBuilds()
    let composing = ULID.generate()
    let made = ULID.generate()
    let other = ULID.generate()
    builds.begin(composing, of: Self.source)
    builds.begin(made, of: Self.source)
    builds.begin(other, of: SessionId(rawValue: "other"))
    #expect(builds.reachFork(made))

    let stopped = builds.stop(of: Self.source)

    #expect(stopped == [made])
    #expect(builds.isStopped(composing))
    #expect(builds.isStopped(made))
    #expect(!builds.isStopped(other))
  }

  /// A build that a cancel stopped before the call that makes its fork makes none.
  @Test func aStoppedBuildDoesNotReachItsFork() {
    let builds = ForkBuilds()
    let fork = ULID.generate()
    builds.begin(fork, of: Self.source)

    #expect(builds.stop(of: Self.source).isEmpty)

    #expect(!builds.reachFork(fork))
  }

  /// A fork with no build here is not stopped: the fork of a `session/fork` request, and a build
  /// that ended before the cancel.
  @Test func aForkWithNoBuildIsNotStopped() {
    let builds = ForkBuilds()
    let fork = ULID.generate()
    builds.begin(fork, of: Self.source)
    builds.end(fork)

    #expect(builds.stop(of: Self.source).isEmpty)

    #expect(!builds.isStopped(fork))
    #expect(!builds.isStopped(ULID.generate()))
  }

  /// A stopped build that made its fork gives the recording folder of that fork after its end,
  /// until the cancel forgets it. A stopped build that made no fork gives none.
  @Test func aStoppedBuildGivesTheNodeOfTheForkThatItRefusedAfterItsEnd() {
    let builds = ForkBuilds()
    let made = ULID.generate()
    let unmade = ULID.generate()
    let node = URL(fileURLWithPath: "/recordings/source/\(made.description)", isDirectory: true)
    builds.begin(made, of: Self.source)
    builds.begin(unmade, of: Self.source)
    #expect(builds.reachFork(made))
    #expect(builds.reachFork(unmade))
    builds.noteFork(made, recordsIn: node)
    #expect(builds.stop(of: Self.source) == [made, unmade].sorted())
    #expect(builds.refusedNode(of: made) == nil)

    builds.end(made)
    builds.end(unmade)

    #expect(builds.refusedNode(of: made) == node)
    #expect(builds.refusedNode(of: unmade) == nil)
    builds.forgetRefusedNode(of: made)
    #expect(builds.refusedNode(of: made) == nil)
  }

  /// A build that no cancel stopped keeps its fork, and gives no folder to wait for.
  @Test func aBuildThatNoCancelStoppedGivesNoRefusedNode() {
    let builds = ForkBuilds()
    let fork = ULID.generate()
    builds.begin(fork, of: Self.source)
    #expect(builds.reachFork(fork))
    builds.noteFork(fork, recordsIn: URL(fileURLWithPath: "/recordings/source/fork"))

    builds.end(fork)

    #expect(builds.refusedNode(of: fork) == nil)
  }

  /// A stop ends the wait of the build that waits now.
  @Test func aStopEndsTheWaitOfTheBuild() {
    let builds = ForkBuilds()
    let fork = ULID.generate()
    let ends = Mutex(0)
    builds.begin(fork, of: Self.source)
    #expect(builds.reachFork(fork))
    builds.whileWaiting(fork) { ends.withLock { $0 += 1 } }
    #expect(ends.withLock { $0 } == 0)

    _ = builds.stop(of: Self.source)

    #expect(ends.withLock { $0 } == 1)
  }

  /// A build that starts its wait after the stop ends the wait at once.
  @Test func aWaitThatStartsAfterTheStopEndsAtOnce() {
    let builds = ForkBuilds()
    let fork = ULID.generate()
    let ends = Mutex(0)
    builds.begin(fork, of: Self.source)
    #expect(builds.reachFork(fork))
    _ = builds.stop(of: Self.source)

    builds.whileWaiting(fork) { ends.withLock { $0 += 1 } }

    #expect(ends.withLock { $0 } == 1)
  }

  /// The wait for the end of a build ends at its end, and not before.
  @Test func theWaitForTheEndOfABuildEndsAtItsEnd() async throws {
    let builds = ForkBuilds()
    let fork = ULID.generate()
    let waits = WatchedValue(false)
    let ended = WatchedValue(false)
    builds.begin(fork, of: Self.source)
    let wait = Task {
      waits.update { $0 = true }
      await builds.waitForEnd(of: fork)
      #expect(ended.value)
    }
    _ = try await waits.wait(for: "the start of the wait for the end of the build") { $0 }

    ended.update { $0 = true }
    builds.end(fork)

    await wait.value
  }

  /// The wait for the end of a fork with no build returns at once.
  @Test func theWaitForTheEndOfNoBuildReturnsAtOnce() async {
    await ForkBuilds().waitForEnd(of: ULID.generate())
  }

  /// The wait for the removal of a folder ends when the folder is removed, and not before.
  @Test func theWaitForARemovalEndsWhenTheFolderIsRemoved() async throws {
    let parent = try Self.makeParent()
    defer { try? FileManager.default.removeItem(at: parent) }
    let folder = parent.appendingPathComponent("node", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let removed = WatchedValue(false)
    let wait = Task {
      await FolderRemovalWait.wait(for: folder)
      #expect(removed.value)
    }
    // An other entry of the parent comes and goes: the wait reads the folder again, and stays.
    let other = parent.appendingPathComponent("other", isDirectory: true)
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
    try FileManager.default.removeItem(at: other)

    removed.update { $0 = true }
    try FileManager.default.removeItem(at: folder)

    await wait.value
  }

  /// The wait for the removal of a folder that is not there returns at once, also when its
  /// parent is not there.
  @Test func theWaitForARemovalOfNoFolderReturnsAtOnce() async throws {
    let parent = try Self.makeParent()
    await FolderRemovalWait.wait(for: parent.appendingPathComponent("node", isDirectory: true))
    try FileManager.default.removeItem(at: parent)

    await FolderRemovalWait.wait(for: parent.appendingPathComponent("node", isDirectory: true))
  }

  /// A cancel of the task ends the wait for a removal that does not come.
  @Test func aCancelEndsTheWaitForARemoval() async throws {
    let parent = try Self.makeParent()
    defer { try? FileManager.default.removeItem(at: parent) }
    let wait = Task { await FolderRemovalWait.wait(for: parent) }

    wait.cancel()

    await wait.value
    #expect(FileManager.default.fileExists(atPath: parent.path))
  }

  /// Makes an empty folder of its own for one test.
  ///
  /// - Returns: The folder.
  /// - Throws: The error of the creation.
  private static func makeParent() throws -> URL {
    let parent = FileManager.default.temporaryDirectory
      .appendingPathComponent("ForkBuildsTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    return parent
  }
}

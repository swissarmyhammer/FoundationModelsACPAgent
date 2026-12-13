import Darwin
import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

/// What a child that a test starts with `Foundation.Process` inherits of the descriptors of the
/// test process. A child that holds a copy of a pipe end that another test owns keeps that pipe
/// open until the child ends, so a reader of the pipe does not get its end.
@Suite struct ChildDescriptorInheritanceTests {
  /// A pipe whose two ends are not close-on-exec, as `pipe(2)` makes them.
  private struct InheritablePipe {
    let readEnd: Int32
    let writeEnd: Int32

    init() throws {
      var ends: [Int32] = [-1, -1]
      try #require(pipe(&ends) == 0)
      readEnd = ends[0]
      writeEnd = ends[1]
      try #require(fcntl(readEnd, F_GETFD) & FD_CLOEXEC == 0)
      try #require(fcntl(writeEnd, F_GETFD) & FD_CLOEXEC == 0)
    }

    func close() {
      Darwin.close(readEnd)
      Darwin.close(writeEnd)
    }
  }

  /// The longest wait for the exit of a child that got SIGKILL, in seconds. It only turns a hang into a
  /// failure that names the wait. Replace it and `waitForExit` with the shared deadline of the tests.
  private static let exitDeadlineSeconds = 30

  /// Waits for the exit event, and fails with the name of the wait when the deadline comes first.
  /// Note: replace with the shared deadline.
  private static func waitForExit(of exit: ProcessExitEvent) async throws {
    let arrived = try await withThrowingTaskGroup(of: Bool.self) { group in
      group.addTask {
        try await exit.wait()
        return true
      }
      group.addTask {
        try await Task.sleep(for: .seconds(exitDeadlineSeconds))
        return false
      }
      defer { group.cancelAll() }
      return try await group.next() ?? false
    }
    #expect(arrived, "the exit of the cat child did not arrive in \(exitDeadlineSeconds) s after SIGKILL")
  }

  /// A `cat` that waits on its standard input, started with `Process`, holds the descriptors 0,
  /// 1 and 2 and no copy of the pipe that is open and not close-on-exec in the test process.
  @Test func aProcessChildHoldsOnlyTheDescriptorsItIsGiven() async throws {
    let inherited = try InheritablePipe()
    defer { inherited.close() }
    let input = Pipe()
    let reader = Process()
    reader.executableURL = URL(fileURLWithPath: "/bin/cat")
    reader.standardInput = input
    reader.standardOutput = FileHandle.nullDevice
    reader.standardError = FileHandle.nullDevice
    let exit = ProcessExitEvent(watching: reader)
    try reader.run()

    let held = try #require(OpenDescriptorCensus.descriptors(ofProcess: reader.processIdentifier))
    // End the child with SIGKILL: it inherits the signal mask of this process, which may block SIGTERM.
    kill(reader.processIdentifier, SIGKILL)
    try await Self.waitForExit(of: exit)
    try input.fileHandleForWriting.close()

    #expect(
      !held.contains(inherited.readEnd) && !held.contains(inherited.writeEnd),
      "the child holds \(held), the test pipe is \(inherited.readEnd) and \(inherited.writeEnd)")
    #expect(held.contains(0) && held.allSatisfy { $0 <= 2 }, "the child holds \(held)")
  }

  /// The control: a plain `posix_spawn` with no `POSIX_SPAWN_CLOEXEC_DEFAULT` gives the child a
  /// copy of each descriptor that is not close-on-exec. It shows that the test above can fail,
  /// and that the census of a child sees a leak.
  @Test func aPlainPosixSpawnChildHoldsTheDescriptorsOfTheTestProcess() throws {
    let inherited = try InheritablePipe()
    defer { inherited.close() }
    var childInput: [Int32] = [-1, -1]
    try #require(pipe(&childInput) == 0)
    defer {
      Darwin.close(childInput[0])
      Darwin.close(childInput[1])
    }
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_adddup2(&actions, childInput[0], 0)
    var child: pid_t = 0
    let path = strdup("/bin/cat")
    defer { free(path) }
    var arguments: [UnsafeMutablePointer<CChar>?] = [path, nil]
    try #require(posix_spawn(&child, "/bin/cat", &actions, nil, &arguments, environ) == 0)

    let held = try #require(OpenDescriptorCensus.descriptors(ofProcess: child))
    Darwin.close(childInput[1])
    childInput[1] = -1
    var status: Int32 = 0
    // The child holds a copy of the write end of its own input, so it never reads the end. End
    // it with SIGKILL: the child inherits the signal mask of this process, which may block SIGTERM.
    kill(child, SIGKILL)
    waitpid(child, &status, 0)

    #expect(held.contains(inherited.readEnd) && held.contains(inherited.writeEnd), "the child holds \(held)")
  }
}

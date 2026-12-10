import Darwin
import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// A shell command that ended gives back each pipe and each kqueue that it took (help card
/// 6c6pszb).
///
/// The FIRST command of a process makes two singletons of swift-subprocess, which the shell runner
/// of Multitool calls. Each one is a kqueue, a shutdown pipe (two ends) and a monitor thread, and
/// it stays for the life of the process, by design:
/// - the process monitor: the global `setup` in
///   `swift-subprocess/Sources/Subprocess/Platforms/Subprocess+BSD.swift:324` (kqueue :337, pipe
///   :347, thread :374);
/// - `AsyncIO.shared` in `swift-subprocess/Sources/Subprocess/IO/AsyncIO+KQueue.swift:59`
///   (kqueue :72, pipe :84, thread :124).
///
/// Thus the measurement runs one warm-up command before its first count. The descriptors are of
/// the whole process, and other suites of the test process open pipes at the same time. Thus the
/// measurement runs in an exit test: a child process that does only this work. There the count is
/// exact: the commands and their surfaces leave no pipe and no kqueue.
@Suite("The descriptors of a shell command")
struct ShellCommandDescriptorTests {
  @Test("after a warm-up command, the commands and the surfaces give back their pipes and kqueues")
  func commandsLeaveNoPipeAndNoKqueue() async throws {
    let result = await #expect(processExitsWith: .success, observing: [\.standardErrorContent]) {
      try await ShellCommandDescriptorMeasurement.run()
    }
    let report = String(decoding: result?.standardErrorContent ?? [], as: UTF8.self)
    #expect(report.contains("pipes "), "\(report)")
  }
}

/// The measurement in the child process of the exit test.
private enum ShellCommandDescriptorMeasurement {
  /// The commands of the measurement, each on its own surface that the measurement shuts down. A
  /// leak of one command or of one surface thus shows as a growth of at least this count.
  static let commandCount = 4

  /// Runs the warm-up command, then the commands, and ends the process with a failure when the
  /// pipes or the kqueues grew. The report goes to the standard error.
  ///
  /// - Throws: What the composition or a command throws.
  static func run() async throws {
    let label = "shell-descriptors"
    let profile = try await makeStubProfile(cacheDirectory: makeResolvedDirectory(label: "\(label)-cache"))
    let settingsFolders = try SettingsFoldersFixture.make(label: label)
    let folder = makeResolvedDirectory(label: "\(label)-folder")
    var configuration = AgentConfiguration.withoutMarketplaces
    configuration.tools.files = .disabled
    configuration.tools.codeContext = .disabled
    configuration.tools.mcp = .enabled(servers: [])
    configuration.tools.shell = .enabled(
      ShellToolOptions(storeDirectory: makeResolvedDirectory(label: "\(label)-store")))
    let context = CatalogContext(
      workingDirectory: folder, configuration: configuration, profile: profile,
      settingsFolders: settingsFolders, mode: .open, environment: [:],
      agentConflictVersions: InertConflictVersionSource(), personNoticeSink: DroppingPersonNoticeSink())
    let warmUp = try await ToolCatalog.sessionSurface(context: context)
    try await runCommand("true", on: warmUp, in: folder)
    await warmUp.shutdown()

    let before = try DescriptorCount.now()
    for _ in 0..<commandCount {
      let surface = try await ToolCatalog.sessionSurface(context: context)
      try await runCommand("true", on: surface, in: folder)
      await surface.shutdown()
    }
    // Each shutdown is awaited, thus the count is final here: the test reads it one time.
    let after = try DescriptorCount.now()
    FileHandle.standardError.write(
      Data("pipes \(before.pipes) -> \(after.pipes), kqueues \(before.kqueues) -> \(after.kqueues)\n".utf8))
    if after != before {
      exit(EXIT_FAILURE)
    }
  }

  /// Runs one shell command through the `shell.execute` verb of `surface`, and waits for its end.
  ///
  /// - Parameters:
  ///   - command: The shell command.
  ///   - surface: A session surface with the shell section on.
  ///   - folder: The working directory of the command.
  /// - Throws: When the surface has no execute verb, or what the call throws.
  private static func runCommand(_ command: String, on surface: SessionSurface, in folder: URL) async throws {
    let runCode = try #require(surface.tools.compactMap { $0 as? MultiTool }.first)
    let execute = try #require(runCode.currentRegistry.tools["shell.execute"])
    let arguments = ["command": command, "workingDirectory": folder.path]
    let json = String(decoding: try JSONEncoder().encode(arguments), as: UTF8.self)
    _ = try await ToolInvoker.invoke(execute, content: try GeneratedContent(json: json))
  }
}

/// The count of the pipes and of the kqueues of this process, from its descriptor table
/// (`proc_pidinfo` with `PROC_PIDLISTFDS`, the table that `lsof -p` reads).
private struct DescriptorCount: Equatable {
  /// The open pipe ends.
  let pipes: Int

  /// The open kqueues.
  let kqueues: Int

  /// The count now.
  ///
  /// - Returns: The count.
  /// - Throws: `POSIXError` when `proc_pidinfo` fails or when the buffer is too small.
  static func now() throws -> DescriptorCount {
    let process = getpid()
    let byteCount = proc_pidinfo(process, PROC_PIDLISTFDS, 0, nil, 0)
    guard byteCount > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    // The table can grow between the two calls: the buffer has room for more entries.
    var entries = [proc_fdinfo](
      repeating: proc_fdinfo(), count: Int(byteCount) / MemoryLayout<proc_fdinfo>.stride * 2 + 64)
    let read = entries.withUnsafeMutableBytes {
      proc_pidinfo(process, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
    }
    guard read > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    // A full buffer can hold less than the whole table: then the count is not complete.
    guard Int(read) < entries.count * MemoryLayout<proc_fdinfo>.stride else {
      throw POSIXError(.ENOBUFS)
    }
    let list = entries.prefix(Int(read) / MemoryLayout<proc_fdinfo>.stride)
    return DescriptorCount(
      pipes: list.filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_PIPE) }.count,
      kqueues: list.filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_KQUEUE) }.count)
  }
}

import Darwin
import Foundation

/// A terminal that a person uses, for the confirmation of the address of a
/// secret (``SecretAddressConfirmation``). A test gives its own terminal.
public protocol PersonTerminal: Sendable {
  /// Why the process cannot ask a person, or `nil` when it can.
  ///
  /// - Returns: The reason that a person reads, or `nil`.
  func refusal() -> String?

  /// Writes a question and reads one line of answer from the terminal.
  ///
  /// - Parameter question: The question.
  /// - Returns: The line with no line end, or `nil` when no line came.
  func ask(_ question: String) -> String?
}

/// The terminal of this process (card ^m9df7c5).
///
/// The process can ask a person only when its standard input and its
/// standard output are terminals, it has a controlling terminal
/// (`/dev/tty`), and no process above it runs the same program (an
/// `acp-agent` server whose shell tool started the command). The question
/// and the answer go through `/dev/tty`, not through the standard streams.
///
/// THIS CHECK IS NOT SAFE AGAINST A MODEL. The shell tool of Multitool
/// starts each command with `/bin/sh -c` through pipes (no pseudo
/// terminal), in a process group of its own, with the environment of the
/// agent and no mark of the agent in it. A command of a model can still:
///
/// - start a pseudo terminal of its own, for example
///   `echo yes | script -q /dev/null acp-agent secrets confirm …`, which
///   gives a terminal on the standard streams and as `/dev/tty`;
/// - leave the process tree of the agent with `setsid` and a double fork,
///   so that no process above it is the agent;
/// - run under a host app whose program is not `acp-agent`, which the check
///   of the processes above does not know.
///
/// So a model that can run shell commands can pass this check. Only a bind
/// that the Keychain holds, with a prompt of the system, stops it.
public struct SystemPersonTerminal: PersonTerminal {
  /// The path of the controlling terminal of a process.
  static let controllingTerminalPath = "/dev/tty"

  /// The mode of the open of the controlling terminal: read and write.
  private static let openMode = "r+"

  /// The id of the first process of the system (`launchd`), where the walk
  /// up the processes ends.
  private static let firstProcessID: pid_t = 1

  /// Makes the terminal of this process.
  public init() {}

  /// Why the process cannot ask a person, or `nil` when it can.
  ///
  /// - Returns: The reason, or `nil`.
  public func refusal() -> String? {
    guard isatty(STDIN_FILENO) != 0, isatty(STDOUT_FILENO) != 0 else {
      return "its input and its output must be a terminal"
    }
    let descriptor = open(Self.controllingTerminalPath, O_RDWR)
    guard descriptor >= 0 else {
      return "it has no controlling terminal"
    }
    close(descriptor)
    if Self.runsUnderTheSameProgram() {
      return "it runs inside a process of the agent"
    }
    return nil
  }

  /// Writes a question to `/dev/tty` and reads one line from it.
  ///
  /// - Parameter question: The question.
  /// - Returns: The line with no line end, or `nil` when no line came.
  public func ask(_ question: String) -> String? {
    guard let tty = fopen(Self.controllingTerminalPath, Self.openMode) else {
      return nil
    }
    defer { fclose(tty) }
    fputs(question, tty)
    fflush(tty)
    var line: UnsafeMutablePointer<CChar>?
    var capacity = 0
    defer { free(line) }
    guard getline(&line, &capacity, tty) > 0, let line else {
      return nil
    }
    return String(cString: line).trimmingCharacters(in: .newlines)
  }

  /// Tells if a process above this process runs the same program: the
  /// command name of the system (`p_comm`) is the same.
  ///
  /// - Returns: `true` when a process above runs the same program.
  static func runsUnderTheSameProgram() -> Bool {
    guard let own = process(getpid()) else {
      return false
    }
    var pid = own.parent
    while pid > firstProcessID, let ancestor = process(pid) {
      if ancestor.name == own.name {
        return true
      }
      guard ancestor.parent != pid else {
        return false
      }
      pid = ancestor.parent
    }
    return false
  }

  /// The command name and the parent of one process, from the kernel.
  ///
  /// - Parameter pid: The id of the process.
  /// - Returns: The name and the id of the parent, or `nil` when the
  ///   kernel gives no record.
  private static func process(_ pid: pid_t) -> (name: String, parent: pid_t)? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var request: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&request, u_int(request.count), &info, &size, nil, 0) == 0, size > 0 else {
      return nil
    }
    let name = withUnsafeBytes(of: info.kp_proc.p_comm) { bytes in
      String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
    return (name, info.kp_eproc.e_ppid)
  }
}

/// Why `acp-agent secrets confirm` recorded no address.
public enum SecretAddressConfirmationError: Error, Equatable, CustomStringConvertible {
  /// The process cannot ask a person: `reason` tells why.
  case noPersonTerminal(reason: String)

  /// No entry with a secret has the key path. `known` lists the key paths
  /// of the entries with a secret.
  case unknownEntry(keyPath: String, known: [String])

  /// The person did not answer `yes`.
  case notConfirmed

  /// The text that a person reads.
  public var description: String {
    switch self {
    case .noPersonTerminal(let reason):
      "\(SecretAddressConfirmation.commandLine) asks a person at a terminal, and \(reason). "
        + "Run it in a terminal window."
    case .unknownEntry(let keyPath, let known) where known.isEmpty:
      "No entry with a keychain reference has the key path \(keyPath); the configuration has no such entry."
    case .unknownEntry(let keyPath, let known):
      "No entry with a keychain reference has the key path \(keyPath). The entries are: "
        + known.joined(separator: ", ") + "."
    case .notConfirmed:
      "The address is not recorded: the answer was not yes."
    }
  }
}

/// The confirmation of the address of one entry with a secret by a person
/// at a terminal: `acp-agent secrets confirm <key path>` (card ^m9df7c5).
///
/// After a hand edit of `config.yaml`, an entry whose address changed gets
/// no secret. The command shows the key path and the address of the entry
/// now, and asks for `yes`. A `yes` records the address as a write of a
/// person does. The command refuses to ask when the process has no person
/// terminal (``PersonTerminal/refusal()``); see ``SystemPersonTerminal`` for
/// what that check cannot stop.
public struct SecretAddressConfirmation {
  /// The command line of the confirmation, for the texts that name it.
  public static let commandLine = "acp-agent secrets confirm"

  /// The answer that records the address.
  static let yes = "yes"

  /// The loader of the configuration of the entry.
  let loader: ConfigurationLoader

  /// The terminal that asks the person.
  let terminal: any PersonTerminal

  /// Makes a confirmation.
  ///
  /// - Parameters:
  ///   - loader: The loader of the configuration of the entry: its user
  ///     level, and the session level of its working directory.
  ///   - terminal: The terminal that asks the person.
  public init(loader: ConfigurationLoader, terminal: any PersonTerminal) {
    self.loader = loader
    self.terminal = terminal
  }

  /// Shows the entry and its address now, asks the person, and records the
  /// address on `yes`.
  ///
  /// - Parameter keyPath: The dotted key path of the entry, such as
  ///   `tools.mcp.github`, `tools.web.apiKeys.tavily` or `cluster`.
  /// - Returns: The recorded entry.
  /// - Throws: ``SecretAddressConfirmationError`` when the process cannot
  ///   ask a person, no entry has the key path, or the answer is not `yes`;
  ///   what the loader throws for a layer that cannot be read.
  public func confirm(keyPath: String) throws -> SecretAddressEntry {
    if let reason = terminal.refusal() {
      throw SecretAddressConfirmationError.noPersonTerminal(reason: reason)
    }
    let entries = try loader.secretAddressEntries()
    guard let entry = entries.first(where: { $0.keyPath == keyPath }) else {
      throw SecretAddressConfirmationError.unknownEntry(
        keyPath: keyPath, known: entries.map(\.keyPath))
    }
    let answer = terminal.ask(Self.question(of: entry))
    guard answer?.trimmingCharacters(in: .whitespaces).lowercased() == Self.yes else {
      throw SecretAddressConfirmationError.notConfirmed
    }
    loader.secretAddressBook.recordPersonWrite([entry], removing: [], firstUse: entries)
    return entry
  }

  /// The question of one entry: its key path, its level and its address
  /// now.
  ///
  /// - Parameter entry: The entry.
  /// - Returns: The question.
  static func question(of entry: SecretAddressEntry) -> String {
    let level =
      switch entry.scope {
      case .user: "the user level"
      case .project(let path): "the project \(path)"
      }
    return "The entry \(entry.keyPath) of \(level) has the address \(entry.address.text).\n"
      + "Type yes to tie its secret to this address: "
  }
}

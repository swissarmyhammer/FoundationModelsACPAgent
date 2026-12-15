// MARK: - The gate of the tests with harnesses (card ^wt1ads5)
//
// A full `swift test` run starts each test of the process at the same time.
// Each harness holds file descriptors (pipes, databases, watchers, child
// processes), so many tests that run together hold more than `OPEN_MAX`
// (10240) descriptors. Then the descriptor of a new pipe has a number of
// 10240 or more, and `posix_spawn_file_actions_adddup2` refuses it with
// `EBADF`: the spawn of a shell command or of an MCP server fails with "Bad
// file descriptor". A high machine load makes each test take longer, so more
// tests overlap and the count goes higher. The gate limits how many tests
// with harnesses run at the same time, so the count stays far below the
// limit. The gate uses no clock: a test waits until an other test releases
// its slot.
//
// A test takes its slot when it makes its first harness: each harness
// factory of ``AgentClientHarness`` asks the ``HarnessRegistry`` of the test
// for the slot. The ``ClosesHarnessesTrait`` gives the registry to the test,
// and releases the slot when the test ends. A harness that a test makes with
// no trait records an issue, so no suite can leave out the gate.

/// The gate that limits how many tests with harnesses run at the same time.
public enum HarnessTestGate {
  /// The count of tests with harnesses that run at the same time in the
  /// test process.
  ///
  /// A test with a harness holds about ten descriptors, and a large one
  /// holds a few tens. A test also holds about 150 routes of the one `FolderWatcher`, each with a
  /// directory descriptor (measured on 2026-12-14 with `SWT_FD_PROBE`: 9553 routes at 64 slots, and
  /// 13718 descriptors, 99.5 % of them directories), so 32 slots halve that peak. Thus this count keeps the descriptors of the tests
  /// with harnesses far below `OPEN_MAX`, with room for the tests with no
  /// harness.
  static let width = 32

  /// The gate of the test process, which ``ClosesHarnessesTrait`` uses.
  public static let shared: SlotQueue = {
    DescriptorProbe.startIfAsked()
    return SlotQueue(width: width)
  }()

  /// How many tests hold a slot of the shared gate now.
  static var heldSlots: Int { shared.heldSlots }
}

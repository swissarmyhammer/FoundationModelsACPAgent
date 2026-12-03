import Foundation
import Testing

/// A pid list that cannot be read is an error, and not a list with no
/// process (task ^jfwhwex). Thus a check that each process of a test folder
/// exited cannot pass when it read no process at all.
@Suite struct ProcessesInDirectoryTests {
  /// The value that a failed `proc_listallpids` gives.
  private static let failedListing: Int32 = -1

  /// The count of pids that the lister of a test gives before it fails.
  private static let countBeforeTheFailure: Int32 = 1

  /// A lister that fails at once: the count of the pids cannot be read.
  private static let listerThatFailsTheCount: ProcessesInDirectory.PidLister = { _, _ in
    failedListing
  }

  /// A lister that gives the count of the pids, and then fails when it must
  /// write the pids into the buffer.
  private static let listerThatFailsTheList: ProcessesInDirectory.PidLister = { buffer, _ in
    buffer == nil ? countBeforeTheFailure : failedListing
  }

  /// The working directory of the checks. No process uses it.
  private static let directory = FileManager.default.temporaryDirectory

  /// When the count of the pids cannot be read, the pids of a directory are
  /// an error.
  @Test
  func aFailedCountOfThePidsIsAnError() {
    #expect(throws: ProcessListError.self) {
      try ProcessesInDirectory.pids(workingIn: Self.directory, listingWith: Self.listerThatFailsTheCount)
    }
  }

  /// When the pids cannot be written into the buffer, the pids of a
  /// directory are an error.
  @Test
  func aFailedListOfThePidsIsAnError() {
    #expect(throws: ProcessListError.self) {
      try ProcessesInDirectory.pids(workingIn: Self.directory, listingWith: Self.listerThatFailsTheList)
    }
  }

  /// When the pids cannot be read, the check that each process exited fails
  /// with an error, and does not tell that each process exited.
  @Test
  func theExitCheckFailsWhenThePidsCannotBeRead() async {
    await #expect(throws: ProcessListError.self) {
      try await ProcessesInDirectory.eachExited(
        workingIn: Self.directory, listingWith: Self.listerThatFailsTheCount)
    }
  }
}

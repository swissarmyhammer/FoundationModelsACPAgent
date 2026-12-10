import Foundation

/// A file presenter of one file with a claim on each coordinated read of the
/// file (card ^bzk6xe7).
///
/// A coordinated read (`NSFileCoordinator`) first asks each presenter of the
/// item to save its changes (`savePresentedItemChanges(completionHandler:)`),
/// and to let the item go (`relinquishPresentedItem(toReader:)`). The read
/// waits until the presenter answers, and it fails when the save gives an
/// error. So this presenter acts as a presenter or a sync engine that holds
/// the item, or as one that cannot give the item.
///
/// The presenter registers itself at the init. A test calls ``remove()`` on
/// each exit path.
final class ItemHoldingPresenter: NSObject, NSFilePresenter, Sendable {
  /// The claim of the presenter on each coordinated read.
  enum Claim: Sendable {
    /// The presenter lets the read go only when the gate opens.
    case holdReads(ReadGate)

    /// The save before each read fails, and with it the read.
    case failSaves

    /// The save before each read waits for the gate, and then fails. So a
    /// read that waits for its end gives a failed read, and not the file.
    case holdThenFailSaves(ReadGate)
  }

  /// The file that the presenter holds.
  let presentedItemURL: URL?

  /// The queue of the calls of the presenter.
  let presentedItemOperationQueue: OperationQueue

  /// The claim of the presenter.
  private let claim: Claim

  /// Makes a presenter of `item` and registers it with `NSFileCoordinator`.
  ///
  /// - Parameters:
  ///   - item: The file.
  ///   - claim: The claim on each coordinated read of the file.
  init(of item: URL, claim: Claim) {
    presentedItemURL = item
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 1
    presentedItemOperationQueue = queue
    self.claim = claim
    super.init()
    NSFileCoordinator.addFilePresenter(self)
  }

  /// Fails the save for ``Claim/failSaves``, and after the gate for
  /// ``Claim/holdThenFailSaves(_:)``, else saves nothing and gives no
  /// error.
  ///
  /// - Parameter completionHandler: The block that gets the error of the
  ///   save, or `nil`.
  func savePresentedItemChanges(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
    switch claim {
    case .holdReads:
      completionHandler(nil)
    case .failSaves:
      completionHandler(CocoaError(.fileWriteUnknown))
    case .holdThenFailSaves(let gate):
      gate.pass()
      completionHandler(CocoaError(.fileWriteUnknown))
    }
  }

  /// Holds the read at the gate for ``Claim/holdReads(_:)``, and then lets
  /// the reader go.
  ///
  /// - Parameter reader: The block that lets the read go.
  func relinquishPresentedItem(
    toReader reader: @escaping @Sendable ((@Sendable () -> Void)?) -> Void
  ) {
    if case .holdReads(let gate) = claim {
      gate.pass()
    }
    reader(nil)
  }

  /// Removes the presenter from `NSFileCoordinator`.
  func remove() {
    NSFileCoordinator.removeFilePresenter(self)
  }
}

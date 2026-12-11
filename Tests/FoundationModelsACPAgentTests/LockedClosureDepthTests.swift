import Foundation
import FoundationModelsExtras
import Synchronization
import Testing

/// The stack depth at each call of a closure, in the order of the calls.
private final class CallDepths: Sendable {
  /// The depths, behind a lock.
  private let depths = Mutex<[Int]>([])

  /// Records the stack depth of the call that runs now.
  func record() {
    let depth = Thread.callStackReturnAddresses.count
    depths.withLock { $0.append(depth) }
  }

  /// The depths, in the order of the calls.
  var all: [Int] {
    depths.withLock { $0 }
  }
}

/// Tests that a closure that the package keeps in a `Mutex` stays the same closure after many reads
/// (note 76 of the lanes, card ^r6h19t5).
///
/// `Mutex` is generic, so it holds its value at the most general abstraction. When the value is a
/// function type, the body of `withLock` gets the closure through an `inout` at the abstraction of
/// the closure type: the compiler wraps it in a reabstraction thunk on the way in and on the way
/// out, and writes the wrapped closure back. Each read thus adds two thunks to the stored closure.
/// Each call then runs through the whole chain, and the release of the chain recurses through it
/// until a thread stack overflows. The tests measure the chain as the stack depth of the call
/// after many reads of one stored closure. Each call comes from the same call site, so a closure
/// that stays the same gives the same depth each time.
///
/// Each test holds the closure in the same lock shape as one site of the package. The marketplace
/// lease holds its closure in a ``LockedAsyncAction`` box, because a bare optional async closure
/// grew by four frames at each read. The end actions keep a bare array: an array holds its
/// elements at the most general abstraction, so a read does not wrap them, and the test of the
/// array is the proof of that.
@Suite struct LockedClosureDepthTests {
  /// The reads of the stored closure between the first and the last measured call. Each read of a
  /// bare closure in a `Mutex` adds two frames (FolderWatch measured 31, 33 … 231 over 101 uses,
  /// card q2k4nws), so 100 reads add many frames to the last call, far more than any one frame.
  static let reads = 100

  /// The release of a marketplace lease: `MarketplaceLease.release` holds an optional async closure
  /// in a box.
  @Test("An async closure in the lock of a marketplace lease has the same call depth after many reads")
  func leaseReleaseKeepsItsDepth() async {
    let depths = CallDepths()
    let release = Mutex<LockedAsyncAction<Void, Void>?>(
      LockedAsyncAction { (_: Void) in depths.record() })

    for _ in 0...Self.reads {
      await release.withLock { $0 }?(())
    }

    #expect(depths.all.first == depths.all.last, "depths of the calls, in order: \(depths.all)")
  }

  /// The end actions of a test: `HarnessRegistry.endActions` holds an array of closures.
  @Test("A closure in an array in the lock of the end actions has the same call depth after many reads")
  func endActionKeepsItsDepth() {
    let depths = CallDepths()
    let actions = Mutex<[@Sendable () -> Void]>([{ depths.record() }])

    for _ in 0...Self.reads {
      actions.withLock { $0 }.first?()
    }

    #expect(depths.all.first == depths.all.last, "depths of the calls, in order: \(depths.all)")
  }
}

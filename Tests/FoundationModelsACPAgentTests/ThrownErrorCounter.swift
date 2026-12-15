import Foundation

/// Counts the Swift errors thrown while a closure runs.
///
/// The count comes from the Swift runtime itself. The runtime calls one hook,
/// `_swift_willThrow`, at every `throw`, in this module or any other, caught
/// or not; the hook installed here adds one to the tally of the task that
/// threw. It is the hook Swift Testing uses to capture a backtrace for each
/// thrown error, which is why a thrown error is costly under test. The hook
/// that was there before still runs.
enum ThrownErrorCounter {
    /// The number of errors thrown inside one `count` call.
    private final class Tally: @unchecked Sendable {
        // Written only by the thread that runs the closure of its `count` call.
        var thrown = 0
    }

    private typealias WillThrowHook = @convention(c) (UnsafeMutableRawPointer) -> Void

    @TaskLocal private static var tally: Tally?

    /// The hook that was installed before this one.
    private nonisolated(unsafe) static var previousHook: WillThrowHook?

    /// Whether the counting hook is installed. Installs it on first use.
    private static let isInstalled: Bool = {
        let processImage = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        guard let slot = dlsym(processImage, "_swift_willThrow") else { return false }
        let hook = slot.assumingMemoryBound(to: WillThrowHook?.self)
        previousHook = hook.pointee
        hook.pointee = { error in
            ThrownErrorCounter.tally?.thrown += 1
            ThrownErrorCounter.previousHook?(error)
        }
        return true
    }()

    /// Runs a closure and counts the errors thrown inside it.
    ///
    /// - Parameter body: The work to observe. It runs synchronously.
    /// - Returns: The number of errors thrown, including those thrown and
    ///   caught inside Foundation.
    /// - Throws: `CounterUnavailable` when the runtime has no hook to install
    ///   into; otherwise rethrows from `body`.
    static func count(_ body: () throws -> Void) throws -> Int {
        guard isInstalled else { throw CounterUnavailable() }
        let tally = Tally()
        try $tally.withValue(tally, operation: body)
        return tally.thrown
    }

    /// The Swift runtime does not export `_swift_willThrow`.
    struct CounterUnavailable: Error {}
}

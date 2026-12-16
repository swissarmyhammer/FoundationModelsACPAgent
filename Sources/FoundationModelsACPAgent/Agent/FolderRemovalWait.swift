import Dispatch
import Foundation

/// The wait for the removal of a folder that another task removes.
///
/// The wait watches the parent of the folder with a kernel event source (a vnode source): each
/// change of the entries of the parent reads the folder again. So the wait uses no clock and no
/// poll, and it ends in the same instant as the removal.
enum FolderRemovalWait {
  /// Waits until `folder` is not there, or until the calling task is cancelled. It returns at
  /// once for a folder that is not there now.
  ///
  /// The source is armed first, and the folder is read after that, so a removal between the two
  /// is not lost. A parent that is removed or renamed takes the folder with it, and ends the wait
  /// too. A parent that cannot be watched ends the wait at once: a parent that is not there has
  /// no such folder, and each other failure goes to the log.
  ///
  /// - Parameter folder: The folder.
  static func wait(for folder: URL) async {
    let parent = folder.deletingLastPathComponent()
    let descriptor = open(parent.path, O_EVTONLY)
    guard descriptor >= 0 else {
      let code = errno
      if code != ENOENT {
        ACPAgentTelemetry.logger(.session).notice(
          "The parent of a folder cannot be watched. The wait for the removal of the folder ends.",
          metadata: ["errno": "\(code)"])
      }
      return
    }
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: descriptor, eventMask: [.write, .delete, .rename],
      queue: DispatchQueue(label: "FolderRemovalWait"))
    let (changes, change) = AsyncStream.makeStream(
      of: Void.self, bufferingPolicy: .bufferingNewest(1))
    source.setRegistrationHandler { change.yield() }
    source.setEventHandler { change.yield() }
    source.setCancelHandler {
      close(descriptor)
      change.finish()
    }
    source.resume()
    defer { source.cancel() }
    for await _ in changes where !FileManager.default.fileExists(atPath: folder.path) {
      return
    }
  }
}

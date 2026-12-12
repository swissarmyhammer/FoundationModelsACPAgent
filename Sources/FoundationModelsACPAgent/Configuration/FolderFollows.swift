import Foundation

/// The follows of working folders, by the one key of each folder (card ^qytf60q).
///
/// A folder can come in two spellings (`/tmp/x` and `/private/tmp/x`): a fork or a resume gives
/// the folder as the record has it. The key of a folder is its canonical path
/// (`URL.canonicalPath`), and the follow computes it one time for each spelling. A
/// release then uses the key of the follow and reads no file system: a folder that is gone at the
/// release (a trashed session, a removed test folder) has the same key as at its follow.
///
/// Each follow counts. The last release of a folder ends its follow, and forgets each spelling of
/// it.
struct FolderFollows: Sendable {
  /// The key of each followed spelling, by its spelling (``spelling(of:)``).
  private var keys: [String: String] = [:]

  /// The count of the follows of each key.
  private var counts: [String: Int] = [:]

  /// Adds one follow of `folder`.
  ///
  /// - Parameter folder: The folder, in the spelling of the caller.
  /// - Returns: The key of the folder.
  @discardableResult
  mutating func follow(_ folder: URL) -> String {
    let key = keys[Self.spelling(of: folder)] ?? folder.canonicalPath
    keys[Self.spelling(of: folder)] = key
    counts[key, default: 0] += 1
    return key
  }

  /// Removes one follow of `folder`, in a spelling that a follow gave.
  ///
  /// - Parameter folder: The folder, in the spelling of a follow.
  /// - Returns: The key of the folder, and `true` when it was the last follow of the folder, or
  ///   `nil` when the folder is not followed.
  mutating func release(_ folder: URL) -> (key: String, isLast: Bool)? {
    guard let key = key(of: folder), let count = counts[key] else {
      return nil
    }
    guard count == 1 else {
      counts[key] = count - 1
      return (key, false)
    }
    counts.removeValue(forKey: key)
    keys = keys.filter { $0.value != key }
    return (key, true)
  }

  /// The key of a followed folder.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The key, or `nil` when no follow of the folder runs.
  func key(of folder: URL) -> String? {
    if let key = keys[Self.spelling(of: folder)], counts[key] != nil {
      return key
    }
    // A spelling that no follow gave, for example a read of the folder through another URL: the
    // canonical path finds the folder when it is followed. This reads the file system.
    let canonical = folder.canonicalPath
    return counts[canonical] == nil ? nil : canonical
  }

  /// The spelling of a folder: its path with no `.`, `..` or slash at its end, with no read of the
  /// file system. Two URLs of one spelling give one entry of the table.
  ///
  /// `URL.standardizedFileURL` is not used: it removes the `/private` start of a path only while
  /// the shorter path is there (`/private/tmp/x` gives `/tmp/x`). Thus the spelling of a folder
  /// would change when the folder is removed, and the release of a removed folder would not find
  /// its follow.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The spelling.
  private static func spelling(of folder: URL) -> String {
    var parts: [Substring] = []
    for part in folder.path.split(separator: "/") {
      switch part {
      case ".":
        continue
      case "..":
        _ = parts.popLast()
      default:
        parts.append(part)
      }
    }
    return "/" + parts.joined(separator: "/")
  }

  /// The count of the follows of a folder.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The count, or `0` when no follow of the folder runs.
  func count(of folder: URL) -> Int {
    key(of: folder).flatMap { counts[$0] } ?? 0
  }

  /// Forgets each follow.
  mutating func removeAll() {
    keys.removeAll()
    counts.removeAll()
  }
}

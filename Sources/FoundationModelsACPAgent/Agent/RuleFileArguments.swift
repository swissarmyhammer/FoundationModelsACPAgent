import Darwin
import Foundation
import FoundationModelsRules
import Operations

/// The files that the arguments of a call name, for the subject of the rule gate.
///
/// Rules selects the rule of a folder itself: its `folders` hint resolves the links of each path,
/// and a text with lines, such as a patch, meets each folder. But the question to the judge names
/// each path as the call writes it, so for a path through a symbolic link it names only the link,
/// and a patch is one long text. So the gate adds, to the arguments that Rules reads, each file of
/// the call as its own value, two times: as the call writes it, made absolute against the session
/// folder, and with each symbolic link resolved. The question then names the real folder. The tool
/// still runs with its own arguments. The resolver of Rules is not public, thus
/// ``resolvedPath(of:)`` is here.
///
/// The step fails closed. A path or a patch that cannot be read or resolved is never left out: the
/// call then gets the treatment of an unresolved call.
///
/// Out of scope: a link that changes between this check and the action. The check resolves a path
/// at the time of the check, and the tool opens it later.
enum RuleFileArguments {
  /// The arguments that Rules reads for one call.
  struct Reading: Equatable, Sendable {
    /// The arguments: as the call gave them, with the files of the call added under
    /// ``RuleFileArguments/filesKey``, or with ``RuleFileArguments/unreadableText`` after them.
    let argumentsJSON: String

    /// `true` when a path or a patch of the call cannot be read or resolved.
    let isUnreadable: Bool
  }

  /// The key of the added files.
  static let filesKey = "resolvedFiles"

  /// The text after arguments whose files cannot be read. It also makes them no JSON text, so
  /// Rules sees no folder, app or domain of them, and each rule with such a hint is a candidate.
  static let unreadableText =
    "The files of this call cannot be read, so it can reach any file: each rule about a folder "
    + "applies to this call."

  /// The name of the files tool and of its endpoint.
  static let filesName = "files"

  /// The keys whose value names a file or a folder in each call, in the normalized form of a key.
  private static let pathKeys: Set<String> = Set(
    [
      "path", "paths", "file", "filePath", "filename", "pathname", "folder", "folders", "dir",
      "directory", "dirpath",
    ].map(OperationKeys.normalized))

  /// The keys whose value names a file only in a call of the files tool, or in a call that can be
  /// one: in each other call they name an item that is no file.
  private static let fileCallKeys: Set<String> = Set(["id", "to", "from"].map(OperationKeys.normalized))

  /// The key of a patch envelope, read as ``fileCallKeys``.
  private static let patchKey = OperationKeys.normalized("patch")

  /// The key that a caller can put a whole payload into, as a JSON text too.
  private static let argumentsWrapperKey = OperationKeys.normalized("arguments")

  /// The headers of a patch that name a file. The patch parser of Multitool is not public, so
  /// this list repeats its markers. The gate reads EACH line with a marker, also in a patch that
  /// the parser refuses, so it never reads fewer files than the parser.
  private static let patchHeaders = [
    "*** Add File:", "*** Update File:", "*** Delete File:", "*** Move to:",
  ]

  /// The separator of the parts of a path.
  private static let separator = "/"

  /// The start of a path in the home folder.
  private static let homePrefix = "~/"

  /// The files that one value of the arguments names.
  private struct Found {
    /// Each path, as the call writes it.
    var written: [String] = []

    /// `true` when a value that names files cannot be read.
    var isUnreadable = false

    /// Adds the files of `other`.
    ///
    /// - Parameter other: The files of another value.
    mutating func add(_ other: Found) {
      written += other.written
      isUnreadable = isUnreadable || other.isUnreadable
    }
  }

  // MARK: - The arguments

  /// The arguments that Rules reads for one call.
  ///
  /// - Parameters:
  ///   - argumentsJSON: The arguments of the call.
  ///   - isFileCall: `true` for a call of the files tool, or a call that can be one: then `id`,
  ///     `to`, `from` and `patch` name files too, and arguments that are no JSON are unreadable.
  ///   - workingFolder: The session folder, which a relative path is in.
  /// - Returns: The arguments. A call that names no file keeps its own text.
  static func reading(of argumentsJSON: String, isFileCall: Bool, in workingFolder: URL) -> Reading {
    guard let value = jsonValue(of: argumentsJSON) else {
      return isFileCall ? unreadable(argumentsJSON) : unchanged(argumentsJSON)
    }
    let found = files(in: value, isFileCall: isFileCall)
    var paths: [String] = []
    for written in found.written.flatMap(readings(of:)) {
      let absolute = absolutePath(of: written, in: workingFolder)
      guard let resolved = resolvedPath(of: absolute) else {
        return unreadable(argumentsJSON)
      }
      paths += [absolute, resolved].filter { !paths.contains($0) }
    }
    guard !found.isUnreadable else {
      return unreadable(argumentsJSON)
    }
    guard !paths.isEmpty else {
      return unchanged(argumentsJSON)
    }
    guard let added = json(of: value, adding: paths) else {
      return unreadable(argumentsJSON)
    }
    return Reading(argumentsJSON: added, isUnreadable: false)
  }

  /// The reading of arguments that name no file.
  private static func unchanged(_ argumentsJSON: String) -> Reading {
    Reading(argumentsJSON: argumentsJSON, isUnreadable: false)
  }

  /// The reading of arguments whose files cannot be read.
  private static func unreadable(_ argumentsJSON: String) -> Reading {
    Reading(argumentsJSON: "\(argumentsJSON) \(unreadableText)", isUnreadable: true)
  }

  /// The value of JSON text, or `nil` when the text is not JSON.
  private static func jsonValue(of json: String) -> Any? {
    try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])
  }

  /// `value` as JSON text with `paths` under ``filesKey``. A value of the caller under that key
  /// stays, so that Rules reads no less than the call gave.
  ///
  /// - Parameters:
  ///   - value: The arguments.
  ///   - paths: The files.
  /// - Returns: The text, or `nil` when it cannot be made.
  private static func json(of value: Any, adding paths: [String]) -> String? {
    var object = value as? [String: Any] ?? [argumentsWrapperKey: value]
    object[filesKey] = object[filesKey].map { [$0] + paths } ?? paths
    let data = try? JSONSerialization.data(
      withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return data.map { String(decoding: $0, as: UTF8.self) }
  }

  // MARK: - The files of the values

  /// The files that a value of the arguments names, at each depth.
  ///
  /// - Parameters:
  ///   - value: The value.
  ///   - isFileCall: `true` for a call of the files tool, or a call that can be one.
  /// - Returns: The files.
  private static func files(in value: Any, isFileCall: Bool) -> Found {
    var found = Found()
    if let array = value as? [Any] {
      array.forEach { found.add(files(in: $0, isFileCall: isFileCall)) }
    }
    guard let object = value as? [String: Any] else {
      return found
    }
    for (key, item) in object.sorted(by: { $0.key < $1.key }) {
      found.add(files(at: OperationKeys.normalized(key), item: item, isFileCall: isFileCall))
    }
    return found
  }

  /// The files that one member of an object names.
  ///
  /// - Parameters:
  ///   - key: The key of the member, in its normalized form.
  ///   - item: The value of the member.
  ///   - isFileCall: `true` for a call of the files tool, or a call that can be one.
  /// - Returns: The files.
  private static func files(at key: String, item: Any, isFileCall: Bool) -> Found {
    if isFileCall, key == patchKey {
      return files(inPatch: item)
    }
    if pathKeys.contains(key) || (isFileCall && fileCallKeys.contains(key)) {
      var found = files(in: item, isFileCall: isFileCall)
      found.written += texts(of: item)
      return found
    }
    if key == argumentsWrapperKey, let text = item as? String, let value = jsonValue(of: text) {
      return files(in: value, isFileCall: isFileCall)
    }
    return files(in: item, isFileCall: isFileCall)
  }

  /// The text of a value, or each text of a list.
  private static func texts(of value: Any) -> [String] {
    if let text = value as? String {
      return text.isEmpty ? [] : [text]
    }
    return (value as? [Any])?.flatMap(texts(of:)) ?? []
  }

  /// The files of a patch envelope: the path of each header line. The lines and the paths are
  /// read as the patch parser of Multitool reads them: a line ends at `\n` or `\r`, and the
  /// spaces around a line and around a path do not count.
  ///
  /// - Parameter value: The value of the `patch` argument.
  /// - Returns: The files. A patch that is no text, that names no file, or with a header with no
  ///   path, is unreadable. A `null` is no patch.
  private static func files(inPatch value: Any) -> Found {
    if value is NSNull {
      return Found()
    }
    guard let patch = value as? String else {
      return Found(isUnreadable: true)
    }
    let lines = patch.unicodeScalars.split { $0 == "\n" || $0 == "\r" }
      .map { String($0).trimmingCharacters(in: .whitespaces) }
    let paths = lines.compactMap { line in
      patchHeaders.first { line.hasPrefix($0) }.map {
        String(line.dropFirst($0.count)).trimmingCharacters(in: .whitespaces)
      }
    }
    return Found(
      written: paths.filter { !$0.isEmpty }, isUnreadable: paths.isEmpty || paths.contains(""))
  }

  // MARK: - The paths

  /// Each reading of a written path: the path as it is, and for a `~/` path or a `file` URL also
  /// the path that a tool that expands it opens.
  private static func readings(of written: String) -> [String] {
    if written.hasPrefix(homePrefix) {
      return [written, (written as NSString).expandingTildeInPath]
    }
    if let url = URL(string: written), url.isFileURL {
      return [written, url.path]
    }
    return [written]
  }

  /// A written path made absolute, as the files tools make it: a path that does not start with
  /// `/` is inside the session folder.
  ///
  /// - Parameters:
  ///   - path: The written path.
  ///   - workingFolder: The session folder.
  /// - Returns: The absolute path, with each part as it is written.
  static func absolutePath(of path: String, in workingFolder: URL) -> String {
    path.hasPrefix(separator)
      ? path : (workingFolder.path as NSString).appendingPathComponent(path)
  }

  /// `path` with each symbolic link resolved, as the system resolves it when it opens or makes the
  /// file: a `..` after a link goes to the parent of the target. A part that is not there yet
  /// stays as it is, so a new file has the real path of its deepest folder that is there. A link
  /// to a file that is not there gives the path of that file.
  ///
  /// - Parameter path: An absolute path.
  /// - Returns: The resolved path, or `nil` when it cannot be known: the path holds a zero byte,
  ///   a part cannot be read, or the path goes through more than `MAXSYMLINKS` links.
  static func resolvedPath(of path: String) -> String? {
    guard !path.utf8.contains(0) else {
      return nil
    }
    var pending = Array(parts(of: path).reversed())
    var resolved: [String] = []
    var links = 0
    while let part = pending.popLast() {
      if part == "." {
        continue
      }
      if part == ".." {
        _ = resolved.popLast()
        continue
      }
      let candidate = separator + (resolved + [part]).joined(separator: separator)
      var status = stat()
      guard lstat(candidate, &status) == 0 else {
        guard errno == ENOENT || errno == ENOTDIR else {
          return nil
        }
        resolved.append(part)
        continue
      }
      guard status.st_mode & S_IFMT == S_IFLNK else {
        resolved.append(part)
        continue
      }
      links += 1
      guard links <= Int(MAXSYMLINKS),
        let target = try? FileManager.default.destinationOfSymbolicLink(atPath: candidate)
      else {
        return nil
      }
      if target.hasPrefix(separator) {
        resolved = []
      }
      pending += parts(of: target).reversed()
    }
    return separator + resolved.joined(separator: separator)
  }

  /// The parts of a path between its `/`, with no empty part.
  private static func parts(of path: String) -> [String] {
    path.unicodeScalars.split(separator: "/").map { String($0) }
  }
}

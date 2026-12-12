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
/// Which values name a file depends on the call. A call of the files tool or of its endpoint has
/// real file arguments, and each header of its patch is one. A call of another tool has the values
/// under the keys that name a path. A call that is not resolved, for example a call of a tool of an
/// MCP server, can name a file under any key, so each of its strings is read, and added when it
/// resolves to another path than it writes.
///
/// The step fails closed for the files tool: a file argument or a patch of it that cannot be read
/// or resolved gives the call the treatment of an unresolved call. Another string that cannot be
/// resolved, for example one too long to be a path, adds nothing: Rules itself reads it as a place
/// that can be in each folder.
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
      "directory", "dirpath", "cwd", "workingDirectory",
    ].map(OperationKeys.normalized))

  /// The key whose value is the path of a file or a folder in a call of the files tool.
  private static let itemKey = OperationKeys.normalized("id")

  /// The keys that a call of the files tool can give a path in, and that are the texts of an edit
  /// there too, so a value of them that cannot be resolved is no unreadable file.
  private static let textOrPathKeys: Set<String> = Set(["to", "from"].map(OperationKeys.normalized))

  /// The key of a patch envelope in a call of the files tool.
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

  /// The folder of the data volume, with a `/` after it. A firmlink makes each folder below it a
  /// folder of `/` too, and `realpath` keeps this form.
  private static let dataVolumePrefix = "/System/Volumes/Data/"

  /// The files that one value of the arguments names, each path as the call writes it.
  private struct Found {
    /// The real file arguments of a call of the files tool: one that cannot be resolved makes the
    /// call unreadable.
    var required: [String] = []

    /// The other paths: one that cannot be resolved adds nothing.
    var optional: [String] = []

    /// `true` when a value that names files cannot be read.
    var isUnreadable = false

    /// Adds the files of `other`.
    ///
    /// - Parameter other: The files of another value.
    mutating func add(_ other: Found) {
      required += other.required
      optional += other.optional
      isUnreadable = isUnreadable || other.isUnreadable
    }
  }

  // MARK: - The arguments

  /// The arguments that Rules reads for one call.
  ///
  /// - Parameters:
  ///   - argumentsJSON: The arguments of the call.
  ///   - isFileTool: `true` for a call of the files tool or of its endpoint: then `id`, `to`,
  ///     `from` and `patch` name files too, a file argument that cannot be resolved is unreadable,
  ///     and arguments that are no JSON are unreadable.
  ///   - isUnresolved: `true` for a call that is not resolved: then each string can name a file.
  ///   - workingFolder: The session folder, which a relative path is in.
  /// - Returns: The arguments. A call that names no file keeps its own text.
  static func reading(
    of argumentsJSON: String, isFileTool: Bool, isUnresolved: Bool, in workingFolder: URL
  ) -> Reading {
    guard let value = jsonValue(of: argumentsJSON) else {
      return isFileTool ? unreadable(argumentsJSON) : unchanged(argumentsJSON)
    }
    let found = files(in: value, isFileTool: isFileTool)
    guard !found.isUnreadable else {
      return unreadable(argumentsJSON)
    }
    let required = places(of: found.required, in: workingFolder)
    guard required.allSatisfy({ $0.resolved != nil }) else {
      return unreadable(argumentsJSON)
    }
    // A call that is not resolved can name a file in any string: in a value, in a key, or in a
    // header line of a patch. A string adds a path only when a link below the session folder, or
    // another spelling, leads it somewhere else, so the session folder is resolved first: else a
    // session folder behind a link would make a path of each string.
    let anyStrings = isUnresolved ? strings(in: value) : []
    let headers = anyStrings.flatMap { files(inPatch: $0).required }
    let base = URL(
      fileURLWithPath: resolvedPath(of: workingFolder.path) ?? workingFolder.path,
      isDirectory: true)
    let all =
      required + places(of: found.optional, in: workingFolder)
      + places(of: anyStrings + headers, in: base).filter { $0.resolved != $0.absolute }
    var paths: [String] = []
    var added: Set<String> = []
    for place in all {
      guard let resolved = place.resolved else {
        continue
      }
      for path in [place.absolute, resolved] where added.insert(path).inserted {
        paths.append(path)
      }
    }
    guard !paths.isEmpty else {
      return unchanged(argumentsJSON)
    }
    guard let withPaths = json(of: value, adding: paths) else {
      return unreadable(argumentsJSON)
    }
    return Reading(argumentsJSON: withPaths, isUnreadable: false)
  }

  /// Each reading of each written path, made absolute and resolved.
  ///
  /// - Parameters:
  ///   - written: The paths, as the call writes them.
  ///   - workingFolder: The session folder.
  /// - Returns: The places. An empty string names no place.
  private static func places(of written: [String], in workingFolder: URL)
    -> [(absolute: String, resolved: String?)]
  {
    written.filter { !$0.isEmpty }.flatMap(readings(of:)).map { path in
      let absolute = absolutePath(of: path, in: workingFolder)
      return (absolute, resolvedPath(of: absolute))
    }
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

  /// The files that a value of the arguments names under its keys, at each depth.
  ///
  /// - Parameters:
  ///   - value: The value.
  ///   - isFileTool: `true` for a call of the files tool or of its endpoint.
  /// - Returns: The files.
  private static func files(in value: Any, isFileTool: Bool) -> Found {
    var found = Found()
    if let array = value as? [Any] {
      array.forEach { found.add(files(in: $0, isFileTool: isFileTool)) }
    }
    guard let object = value as? [String: Any] else {
      return found
    }
    for (key, item) in object.sorted(by: { $0.key < $1.key }) {
      found.add(files(at: OperationKeys.normalized(key), item: item, isFileTool: isFileTool))
    }
    return found
  }

  /// The files that one member of an object names.
  ///
  /// - Parameters:
  ///   - key: The key of the member, in its normalized form.
  ///   - item: The value of the member.
  ///   - isFileTool: `true` for a call of the files tool or of its endpoint.
  /// - Returns: The files.
  private static func files(at key: String, item: Any, isFileTool: Bool) -> Found {
    if isFileTool, key == patchKey {
      return files(inPatch: item)
    }
    if key == argumentsWrapperKey, let value = payload(of: item) {
      return files(in: value, isFileTool: isFileTool)
    }
    var found = files(in: item, isFileTool: isFileTool)
    if pathKeys.contains(key) || (isFileTool && key == itemKey) {
      if isFileTool {
        found.required += texts(of: item)
      } else {
        found.optional += texts(of: item)
      }
    } else if isFileTool, textOrPathKeys.contains(key) {
      found.optional += texts(of: item)
    }
    return found
  }

  /// The value of a payload that comes as a JSON text, or `nil` for another value.
  private static func payload(of value: Any) -> Any? {
    (value as? String).flatMap(jsonValue(of:))
  }

  /// Each string and each key of a value, at each depth, with those of a payload in an
  /// `arguments` wrapper. A tool can take a path as a key.
  private static func strings(in value: Any) -> [String] {
    if let text = value as? String {
      return [text]
    }
    if let array = value as? [Any] {
      return array.flatMap(strings(in:))
    }
    guard let object = value as? [String: Any] else {
      return []
    }
    return object.sorted { $0.key < $1.key }.flatMap { key, item in
      let wrapped =
        OperationKeys.normalized(key) == argumentsWrapperKey ? payload(of: item) : nil
      return [key] + strings(in: wrapped ?? item)
    }
  }

  /// The text of a value, or each text of a list.
  private static func texts(of value: Any) -> [String] {
    if let text = value as? String {
      return [text]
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
    return Found(required: paths, isUnreadable: paths.isEmpty || paths.contains(""))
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
  /// to a file that is not there gives the path of that file. The parts that are there have the
  /// names that the disk holds, not the letter case of `path`, and a path through the folder of
  /// the data volume comes as the path of `/`.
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
    return namedAsOnDisk(resolved)
  }

  /// The path of `parts`, which hold no link, with the names of the disk: `realpath` of the
  /// longest start that it can read, then the other parts as they are.
  private static func namedAsOnDisk(_ parts: [String]) -> String {
    for count in stride(from: parts.count, to: 0, by: -1) {
      let existing = separator + parts.prefix(count).joined(separator: separator)
      guard let real = realpath(existing, nil) else {
        continue
      }
      defer { free(real) }
      let rest = parts.dropFirst(count)
      return ([withoutDataVolume(String(cString: real))] + rest).joined(separator: separator)
    }
    return separator + parts.joined(separator: separator)
  }

  /// `path` as the path of `/`, when it goes through the folder of the data volume and the two
  /// paths name one file.
  private static func withoutDataVolume(_ path: String) -> String {
    guard path.hasPrefix(dataVolumePrefix) else {
      return path
    }
    let short = separator + path.dropFirst(dataVolumePrefix.count)
    var long = stat()
    var shortStatus = stat()
    guard stat(path, &long) == 0, stat(short, &shortStatus) == 0,
      long.st_dev == shortStatus.st_dev, long.st_ino == shortStatus.st_ino
    else {
      return path
    }
    return short
  }

  /// The parts of a path between its `/`, with no empty part.
  private static func parts(of path: String) -> [String] {
    path.unicodeScalars.split(separator: "/").map { String($0) }
  }
}

import Foundation
import FoundationModelsExtras
import Graphiti

// The findings of the profile files on the `models` endpoint (D251), with the
// shared `Diagnostic` type of Extras: the query `diagnostics(cwd:)`, and the
// field `diagnostics` of a profile.

/// What a finding of a profile file is about, as a fixed code of the catalog
/// contract. The raw value is the code. The code names the finding, and the
/// severity tells its effect. A file with more than one fault has one finding:
/// the first fault that stops its load.
enum ProfileDiagnosticCode: String {
  /// The file cannot be read as UTF-8 text.
  case failedRead = "FAILED_READ"

  /// The file has a key that a profile does not have.
  case unknownKey = "UNKNOWN_KEY"

  /// The `name` value of the file is not the name of the file.
  case mismatchedName = "MISMATCHED_NAME"

  /// The text of the file does not decode as a profile for an other cause.
  case decodeFailure = "DECODE_FAILURE"

  /// The `requires` value of the file is higher than the version of the agent.
  case requiresNewerVersion = "REQUIRES_NEWER_VERSION"

  /// The code of the error of a profile file.
  ///
  /// - Parameter error: The error.
  init(_ error: ProfileFileError) {
    switch error {
    case .unreadable:
      self = .failedRead
    case .unknownKey:
      self = .unknownKey
    case .nameMismatch:
      self = .mismatchedName
    case .malformed, .notAMapping, .invalidValue, .noStandardModel:
      self = .decodeFailure
    }
  }
}

extension CatalogDiagnostic {
  /// Makes the diagnostic of a profile file. The severity is `ERROR`, because
  /// the profile does not load.
  ///
  /// - Parameters:
  ///   - code: The code of the finding.
  ///   - name: The name of the profile.
  ///   - path: The path of the file.
  ///   - message: The text of the finding.
  private init(profileCode code: ProfileDiagnosticCode, name: String, path: String, message: String)
  {
    self.init(
      code: code.rawValue, severity: .error, id: ToolkitID(name), path: path, message: message)
  }

  /// Makes the diagnostic of a profile note, with the text of the note.
  ///
  /// - Parameter note: The note.
  init(_ note: ModelsGraphProfileNote) {
    self.init(
      profileCode: .requiresNewerVersion, name: note.name, path: note.path, message: note.text)
  }

  /// Makes the diagnostic of the error of a profile file.
  ///
  /// - Parameters:
  ///   - error: The error.
  ///   - entry: The entry of the file.
  init(_ error: ProfileFileError, of entry: ProfileEntry) {
    self.init(
      profileCode: ProfileDiagnosticCode(error), name: entry.name, path: entry.path,
      message: "The profile \"\(entry.name)\" does not load: \(error.description).")
  }
}

extension ModelsEngine {
  /// Each finding of the profile files of every layer: one for each file that
  /// does not load, with the findings of the files whose `requires` is too high.
  ///
  /// - Parameter cwd: The working directory of the project layer, or `nil`
  ///   for the user layer and the marketplace layer.
  /// - Returns: The findings, in layer order.
  func diagnostics(cwd: URL?) -> [CatalogDiagnostic] {
    profileLayers.notLoaded(cwd: cwd).compactMap { entry in
      entry.error.map { CatalogDiagnostic($0, of: entry) }
        ?? note(of: entry).map(CatalogDiagnostic.init)
    }
  }

  /// The findings of the id of a profile in each layer, for example of a file
  /// of a higher layer that does not load.
  ///
  /// The row does not hold the findings. This function reads the files, thus
  /// a query that does not select `diagnostics` makes no such read.
  ///
  /// - Parameter profile: The row of the profile.
  /// - Returns: The findings, in layer order.
  func diagnostics(of profile: ModelsGraphProfile) -> [CatalogDiagnostic] {
    diagnostics(cwd: profile.cwd).filter { $0.id == profile.id }
  }
}

extension ModelsGraphProfile {
  /// `ModelProfile.diagnostics`: ``ModelsEngine/diagnostics(of:)``.
  ///
  /// - Parameter context: The context of the call.
  /// - Returns: The findings, in layer order.
  func diagnostics(context: ModelsGraphContext, arguments _: NoArguments) -> [CatalogDiagnostic] {
    context.engine.diagnostics(of: self)
  }
}

extension ModelsGraphResolver {
  /// `Query.diagnostics`.
  func diagnostics(context: ModelsGraphContext, arguments: ModelsGraphProfilesArguments) throws
    -> Page<CatalogDiagnostic>
  {
    let cwd = try Self.workingDirectory(arguments.cwd)
    // The working directory is a part of the identity of the list: a cursor of
    // another project layer gives INVALID_CURSOR.
    return try CatalogDiagnostic.page(
      of: context.engine.diagnostics(cwd: cwd), request: arguments.pageRequest(),
      list: PageList("diagnostics", parts: cwd.map { [$0.path] } ?? []))
  }
}

extension ModelsGraphAPI {
  /// The `Query.diagnostics` field, with the `cwd` argument that each query of
  /// the profiles has. The field of `addDiagnostics(at:)` has no argument.
  static func diagnosticsField() -> RootField {
    Field("diagnostics", at: ModelsGraphResolver.diagnostics) {
      Argument("cwd", at: \.cwd).description(cwdDescription)
      Argument(GraphQLPage.firstArgument, at: \.first).defaultValue(ListPaging.defaultSize)
        .description(ListPaging.firstText)
      Argument(GraphQLPage.afterArgument, at: \.after).description(ListPaging.afterText)
    }
    .description(
      "One finding for each profile file that does not load, in each layer. FAILED_READ: the file cannot be "
        + "read. UNKNOWN_KEY: the file has a key that a profile does not have. MISMATCHED_NAME: the name key is not "
        + "the name of the file. DECODE_FAILURE: the text does not decode for an other cause. REQUIRES_NEWER_VERSION: the requires key "
        + "names an agent version that is higher than this agent.")
  }
}

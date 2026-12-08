import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The wire errors of `_sah/session/emptyTrash` for the errors of the delete
/// plan of Router (`SessionDeletionError`, card ^q293d42).
@Suite struct SessionTrashErrorTests {
  /// The id of the session of each error.
  private static let id = ULID()

  /// The path of each error.
  private static let path = "/recordings/one/index.md"

  /// Gives the wire error of a plan error.
  ///
  /// - Parameter error: The plan error.
  /// - Returns: The request error.
  /// - Throws: A failed requirement when the error is not a request error.
  private static func requestError(of error: SessionDeletionError) throws -> RequestError {
    let wire = RoutedACPAgent.deletionError(error)
    if let convertible = wire as? any RequestErrorConvertible {
      return convertible.requestError
    }
    return try #require(wire as? RequestError)
  }

  /// The `code` member of the data of an error.
  ///
  /// - Parameter error: The request error.
  /// - Returns: The code, or `nil`.
  private static func dataCode(of error: RequestError) -> String? {
    guard case .object(let data)? = error.data, case .string(let code)? = data["code"] else {
      return nil
    }
    return code
  }

  /// A move conflict has the code `MOVE_CONFLICT`.
  @Test func aMoveConflictHasItsCode() throws {
    let error = try Self.requestError(of: .moveConflict(id: Self.id, path: Self.path))

    #expect(Self.dataCode(of: error) == RoutedACPAgent.DeletionErrorCode.moveConflict)
  }

  /// An unreadable session has the code `UNREADABLE_SESSION`.
  @Test func anUnreadableSessionHasItsCode() throws {
    let error = try Self.requestError(of: .unreadableSession(path: Self.path))

    #expect(Self.dataCode(of: error) == RoutedACPAgent.DeletionErrorCode.unreadableSession)
  }

  /// A duplicate session has the code `DUPLICATE_SESSION`.
  @Test func aDuplicateSessionHasItsCode() throws {
    let error = try Self.requestError(of: .duplicateSession(id: Self.id, paths: [Self.path]))

    #expect(Self.dataCode(of: error) == RoutedACPAgent.DeletionErrorCode.duplicateSession)
  }

  /// The message of a coded plan error is the text of Router, which tells
  /// what to correct.
  @Test func theMessageIsTheTextOfRouter() throws {
    let plan = SessionDeletionError.unreadableSession(path: Self.path)

    #expect(try Self.requestError(of: plan).message == plan.errorDescription)
  }

  /// A live session in the plan is `LIVE_SESSION`.
  @Test func aLiveSessionIsLiveSession() throws {
    let error = try Self.requestError(of: .liveSession(Self.id))

    #expect(
      SAH.Trash.EmptyTrashError(error)
        == .liveSession(sessionIds: [SessionId(rawValue: Self.id.ulidString)]))
  }

  /// An unknown session in the plan is resource-not-found (`-32002`).
  @Test func anUnknownSessionIsNotFound() throws {
    #expect(try Self.requestError(of: .unknownSession(Self.id)).code == .resourceNotFound)
  }
}

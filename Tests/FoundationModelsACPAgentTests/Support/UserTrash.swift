import Foundation

/// The Trash of the user, for the tests that move a file there.
enum UserTrash {
  /// Removes the item with the name `name` from the Trash, when it is there.
  ///
  /// - Parameter name: The name of the item. A test gives a unique name, so no other item of the
  ///   user has it.
  static func remove(named name: String) {
    let files = FileManager.default
    guard
      let trash = try? files.url(
        for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
    else {
      return
    }
    try? files.removeItem(at: trash.appendingPathComponent(name))
  }
}

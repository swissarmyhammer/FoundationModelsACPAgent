/// The exact comparison of a text of a caller.
///
/// `==` of Swift counts two texts with different bytes as equal when Unicode
/// says that they are the same text: the Greek question mark (U+037E) and
/// `;`, the Kelvin sign (U+212A) and `K`, or the two spellings of an accented
/// letter. A program, a server and the Keychain read the bytes. So a
/// comparison that lets a call have something (a secret, a record, a trust)
/// compares the bytes. A comparison that refuses can use `==`, which refuses
/// more.
extension String {
  /// The UTF-8 bytes, as a key that only the same bytes give.
  var exactBytes: [UInt8] { Array(utf8) }

  /// `true` when the two texts have the same bytes.
  ///
  /// - Parameter other: The other text.
  /// - Returns: `true` for the same bytes.
  func hasSameBytes(as other: String) -> Bool {
    utf8.elementsEqual(other.utf8)
  }
}

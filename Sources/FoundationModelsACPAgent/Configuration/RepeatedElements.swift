/// The elements that occur more than one time, for the rules of the secrets
/// that refuse a name or a key that is not unique.
extension Sequence where Element: Hashable {
  /// Each element that occurs two times or more.
  var repeatedElements: Set<Element> {
    let counts = Dictionary(map { ($0, 1) }, uniquingKeysWith: +)
    return Set(counts.filter { $0.value > 1 }.keys)
  }
}

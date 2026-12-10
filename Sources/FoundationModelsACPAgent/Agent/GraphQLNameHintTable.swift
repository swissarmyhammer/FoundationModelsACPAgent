/// The builder of the name hints of an endpoint of this package (Extras
/// `GraphQLNameCorrection`): the real name of each old name, by the key
/// `<Type>.<old name>` for a field or an `input` field, and
/// `<Type>.<field>.<old name>` for an argument.
///
/// A GraphQL document is strict: an old name fails validation. A hint only adds
/// the real name to the correction of that failure. It is for an old name that
/// is too far by spelling for the nearest search of Extras.
///
/// The builder is not tied to this package. Extras gives a shared builder,
/// `GraphQLNameHints`, next to `GraphQLNameCorrection` (card ^yb81107); when it
/// comes, this enum goes and each endpoint uses the shared one.
enum GraphQLNameHintTable {
  /// Gives the hints that send each old name to one real name, at each
  /// position.
  ///
  /// - Parameters:
  ///   - oldNames: The old names of the real name.
  ///   - realName: The real name of the schema.
  ///   - positions: The positions of the name: a type, for example
  ///     `Mutation` or `UpdateSettingInput`, or the coordinate of a field
  ///     whose argument the name is, for example `Query.setting`.
  /// - Returns: The hints, by the key `<position>.<old name>`.
  static func hints(
    from oldNames: [String], to realName: String, at positions: [String]
  ) -> [String: String] {
    Dictionary(
      uniqueKeysWithValues: positions.flatMap { position in
        oldNames.map { oldName in ("\(position).\(oldName)", realName) }
      })
  }

  /// Joins tables of hints into one table.
  ///
  /// - Parameter tables: The tables. No two tables have the same key.
  /// - Returns: The table.
  static func joined(_ tables: [[String: String]]) -> [String: String] {
    tables.reduce(into: [:]) { joined, table in
      joined.merge(table) { first, _ in
        preconditionFailure("Two name hints have the same key, with \(first).")
      }
    }
  }
}

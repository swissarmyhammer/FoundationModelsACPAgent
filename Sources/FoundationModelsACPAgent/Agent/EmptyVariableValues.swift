import GraphQL

/// The check of the empty strings in the variables of a GraphQL call.
///
/// The GraphQL library (4.4.0) ends the process when a variable gives the
/// empty string where an enum goes: to name a near value of the enum in its
/// error, `lexicalDistance` makes the range `1...0`. This is also so for an
/// enum in a list and in a field of an input object. A `""` in the text of a
/// document does not do this, because the library quotes it first.
///
/// So the empty string passes only where a type shows that a scalar goes: the
/// declared type of the variable, and below an input object the type of the
/// field in the schema. The check refuses each other place, also a place whose
/// type it cannot find.
enum EmptyVariableValues {
  /// The scalars of the GraphQL specification, which each schema has.
  private static let builtInScalars: Set<String> = ["String", "ID", "Int", "Float", "Boolean"]

  /// `true` when each empty string in the variables goes where a scalar goes.
  ///
  /// - Parameters:
  ///   - variables: The values of the variables, at most
  ///     ``GraphQLDocumentLimits/mostValueDepth`` deep.
  ///   - document: The document, which declares the type of each variable.
  ///   - schema: The schema of the endpoint, or `nil` when the caller does not
  ///     have it. Without it only a built-in scalar shows that a scalar goes.
  /// - Returns: `true` when the library can read the variables.
  static func areOnlyTexts(
    _ variables: [String: Map], of document: Document, in schema: GraphQLSchema?
  ) -> Bool {
    document.definitions
      .compactMap { $0 as? OperationDefinition }
      .flatMap(\.variableDefinitions)
      .allSatisfy { definition in
        guard let value = variables[definition.variable.name.value] else {
          return true
        }
        return isText(value, as: name(of: definition.type), in: schema)
      }
  }

  /// `true` when each empty string in a value goes where a scalar goes.
  ///
  /// - Parameters:
  ///   - value: The value.
  ///   - typeName: The name of the type of the value, without its list and
  ///     non-null marks, or `nil` when it is not known.
  ///   - schema: The schema, or `nil`.
  /// - Returns: `true` when the library can read the value.
  private static func isText(
    _ value: Map, as typeName: String?, in schema: GraphQLSchema?
  ) -> Bool {
    let type = typeName.flatMap { schema?.getType(name: $0) }
    if typeName.map(builtInScalars.contains) == true || type is GraphQLScalarType {
      return true
    }
    switch value {
    case .string(let text):
      return !text.isEmpty
    case .array(let items):
      return items.allSatisfy { isText($0, as: typeName, in: schema) }
    case .dictionary(let entries):
      let fields = (type as? GraphQLInputObjectType).flatMap { try? $0.fields() }
      return entries.allSatisfy { entry in
        let fieldType = fields?[entry.key].flatMap { getNamedType(type: $0.type) }
        return isText(entry.value, as: fieldType?.name, in: schema)
      }
    default:
      return true
    }
  }

  /// The name of a declared type, without its list and non-null marks.
  ///
  /// - Parameter type: The type, as the document writes it.
  /// - Returns: The name, or `nil` for a form that the check does not know.
  private static func name(of type: any GraphQL.`Type`) -> String? {
    switch type {
    case let named as NamedType:
      named.name.value
    case let list as ListType:
      name(of: list.type)
    case let nonNull as NonNullType:
      name(of: nonNull.type)
    default:
      nil
    }
  }
}

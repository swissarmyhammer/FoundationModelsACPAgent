import FoundationModelsExtras
import GraphQL

/// The refusals of a value that the engine reads as another value than the
/// rules read. Each is a bypass of a rule that reads arguments:
///
/// - an integer for an `ID`: the rules read `2024`, the engine gets `"2024"`;
/// - one value where a list goes: the rules read a text, the engine gets a
///   list of one;
/// - a variable inside the literal of a custom scalar: the rules read the
///   value of the variable, the engine drops it;
/// - a number for a `Boolean`: the rules read `0`, the engine gets `false`.
///
/// The composed endpoint of Multitool refuses the same forms. Remove this when the gate gives a rule the value that
/// the engine reads (FoundationModelsExtras, the gate step).
enum CoercedValues {
  /// The code of an integer for an `ID`.
  static let integerIDCode = "INTEGER_FOR_ID"

  /// The code of one value where a list goes.
  static let singleValueCode = "SINGLE_VALUE_FOR_LIST"

  /// The code of a variable inside the literal of a custom scalar.
  static let variableInScalarCode = "VARIABLE_IN_CUSTOM_SCALAR"

  /// The code of a number for a `Boolean`.
  static let numberForBooleanCode = "NUMBER_FOR_BOOLEAN"

  /// The name of the scalar of a truth value.
  private static let booleanScalar = "Boolean"

  /// The name of the scalar of an id.
  private static let idScalar = "ID"

  /// The text of each code. No text holds a part of the document. Each says
  /// the form to write.
  private static let messages: [String: String] = [
    integerIDCode:
      "An ID is a string, so the document did not run. Write the id in quotes, for example "
      + "\"2024\".",
    singleValueCode:
      "One value stands where a list goes, so the document did not run. Write a list, for "
      + "example [\"x\"].",
    variableInScalarCode:
      "A variable stands inside a value of a custom scalar, so the document did not run. Give "
      + "the whole value as one variable, or write it with no variable.",
    numberForBooleanCode:
      "A number stands where true or false goes, so the document did not run. Write true or "
      + "false.",
  ]

  /// The refusal of a document and its variables.
  ///
  /// - Parameters:
  ///   - document: The document, as the name rewrite of the endpoint gives it.
  ///   - variables: The values of the variables.
  ///   - schema: The schema of the endpoint.
  /// - Returns: The refusal, or `nil`.
  static func refusal(
    in document: Document, variables: [String: Map], schema: GraphQLSchema
  ) -> GraphQLFieldDenial? {
    let code =
      validate(schema: schema, ast: document, rules: [literals]).first?.message
      ?? variableCode(in: document, variables: variables, schema: schema)
    return code.map { GraphQLFieldDenial(code: $0, message: messages[$0] ?? "") }
  }

  /// The rule of the literals, also of the defaults of the variables. The
  /// message of each error is the code of the refusal.
  @Sendable
  private static func literals(context: ValidationContext) -> Visitor {
    Visitor(enter: { node, _, _, _, _ in
      func report(_ code: String) {
        context.report(error: GraphQLError(message: code, nodes: [node]))
      }
      guard node is any GraphQL.Value, !(node is Variable), !(node is NullValue) else {
        return .continue
      }
      if !(node is ListValue), context.inputType.map({ nullable($0) is GraphQLList }) == true {
        report(singleValueCode)
        return .skip
      }
      if node is IntValue, getNamedType(type: context.inputType)?.name == idScalar {
        report(integerIDCode)
        return .continue
      }
      let isScalarLiteral =
        switch node {
        case is ListValue:
          context.parentInputType.map { !(nullable($0) is GraphQLList) } == true
        case is ObjectValue:
          context.inputType != nil
            && !(getNamedType(type: context.inputType) is GraphQLInputObjectType)
        default:
          false
        }
      guard isScalarLiteral, let value = node as? any GraphQL.Value else {
        return .continue
      }
      if holdsVariable(value) {
        report(variableInScalarCode)
      }
      return .skip
    })
  }

  /// A type without its non-null mark.
  private static func nullable(_ type: any GraphQLType) -> any GraphQLType {
    (type as? GraphQLNonNull)?.ofType ?? type
  }

  /// `true` when a value is a variable or holds one. The value is within the
  /// value limit of the document, so the calls stay few.
  private static func holdsVariable(_ value: any GraphQL.Value) -> Bool {
    if let list = value as? ListValue {
      return list.values.contains(where: holdsVariable)
    }
    if let object = value as? ObjectValue {
      return object.fields.contains { holdsVariable($0.value) }
    }
    return value is Variable
  }

  // MARK: - The values of the variables

  /// The code of the first value of a variable that the engine changes, by the
  /// declared type of each variable of each operation.
  private static func variableCode(
    in document: Document, variables: [String: Map], schema: GraphQLSchema
  ) -> String? {
    for case let operation as OperationDefinition in document.definitions {
      for definition in operation.variableDefinitions {
        guard let value = variables[definition.variable.name.value],
          let code = code(of: value, declaredAs: definition.type, in: schema)
        else {
          continue
        }
        return code
      }
    }
    return nil
  }

  /// The code of a value, by the type node of its variable.
  private static func code(
    of value: Map, declaredAs node: any Node, in schema: GraphQLSchema
  ) -> String? {
    if let nonNull = node as? NonNullType {
      return code(of: value, declaredAs: nonNull.type, in: schema)
    }
    if let list = node as? ListType {
      guard let items = value.array else {
        return isAbsent(value) ? nil : singleValueCode
      }
      return items.lazy.compactMap { code(of: $0, declaredAs: list.type, in: schema) }.first
    }
    guard let named = node as? NamedType, let type = schema.getType(name: named.name.value) else {
      return nil
    }
    return code(of: value, at: type)
  }

  /// The code of a value, by a type of the schema.
  private static func code(of value: Map, at type: any GraphQLType) -> String? {
    if let nonNull = type as? GraphQLNonNull {
      return code(of: value, at: nonNull.ofType)
    }
    if let list = type as? GraphQLList {
      guard let items = value.array else {
        return isAbsent(value) ? nil : singleValueCode
      }
      return items.lazy.compactMap { code(of: $0, at: list.ofType) }.first
    }
    if let object = type as? GraphQLInputObjectType {
      guard let given = value.dictionary, let fields = try? object.fields() else {
        return nil
      }
      return fields.lazy.compactMap { name, field in
        given[name].flatMap { code(of: $0, at: field.type) }
      }.first
    }
    guard case .number = value, let name = (type as? GraphQLScalarType)?.name else {
      return nil
    }
    switch name {
    case idScalar: return integerIDCode
    case booleanScalar: return numberForBooleanCode
    default: return nil
    }
  }

  /// `true` for no value.
  private static func isAbsent(_ value: Map) -> Bool {
    value == .null || value == .undefined
  }
}

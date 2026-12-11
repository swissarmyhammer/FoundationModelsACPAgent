import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool
import GraphQL

/// The refusals of a GraphQL call that the rule gate cannot read.
///
/// `GraphQLGate.check` of Extras allows a call when it cannot read its
/// document: it reads with `try?`. It does so, for example, for an integer
/// literal that does not fit 64 bits. When it cannot encode the arguments of a
/// field (an infinite number, or a variable with no value), it gives its
/// checks the empty object. And the validation of GraphQL 4.4.0
/// (`ValuesOfCorrectTypeRule`) stops its check of each later literal of the
/// document at a list or object literal that fits no type, so the engine runs
/// a document that it must refuse.
///
/// So the agent does not rely on the answer of the gate. Before the gate, it
/// refuses:
///
/// - a number that the gate or the engine cannot read as written
///   (``numberCode``);
/// - an argument that a directive does not declare, which the library never
///   reports (``directiveArgumentCode``);
/// - a wrong literal that the library does not report (``literalCode``);
/// - a variable with no value, on a path whose gate the agent does not call
///   (``variableCode``);
/// - a call that the reading steps of the gate cannot do (``unreadableCode``).
///
/// ``OverlappingFields`` applies the first three on each path.
enum GateReadableDocument {
  /// The code of a number that is out of range.
  static let numberCode = "NUMBER_OUT_OF_RANGE"

  /// The code of an argument that a directive does not declare.
  static let directiveArgumentCode = "UNKNOWN_DIRECTIVE_ARGUMENT"

  /// The code of a wrong literal that the library does not report.
  static let literalCode = "INVALID_LITERAL"

  /// The code of a field argument that reads a variable with no value.
  static let variableCode = "VARIABLE_WITHOUT_VALUE"

  /// The code of a call that the gate cannot read.
  static let unreadableCode = "GATE_CANNOT_READ"

  /// The integers that a document and its variables can hold: the `Int` of
  /// the GraphQL specification, a signed 32-bit integer (section "Int").
  ///
  /// The rule holds at each position, also for an `ID`, a `Float` and a
  /// custom scalar, because the reader of the gate has no types. No input of a
  /// schema of the agent needs a larger number: its large numbers, for example
  /// `sizeBytes`, are `Float` fields of results. An `ID` can be a string.
  private static let integers = Double(Int32.min)...Double(Int32.max)

  /// The text of ``numberCode``. It holds no part of the document.
  private static let numberMessage =
    "A number in the document or in its variables is out of range, so the document did not run. An "
    + "integer must fit 32 bits (\(Int32.min) to \(Int32.max)), and a decimal number must be "
    + "finite. Send a large id as a string."

  /// The text of ``directiveArgumentCode``. It holds no part of the document.
  private static let directiveArgumentMessage =
    "A directive of the document has an argument that the directive does not declare, so the "
    + "document did not run. Remove the argument."

  /// The text of ``literalCode``. It holds no part of the document.
  private static let literalMessage =
    "A value in the document does not fit its type, or an input object has an unknown or a missing "
    + "field, so the document did not run. Correct the values of the document."

  /// The text of ``variableCode``. It holds no part of the document.
  private static let variableMessage =
    "A field argument reads a variable that has no value in variables, so the rules cannot read the "
    + "argument, and the document did not run. Give each variable a value, also one with a default, "
    + "or leave the argument out."

  /// The text of ``unreadableCode``. It holds no part of the document.
  private static let unreadableMessage =
    "The rules cannot read this call, so it did not run: check the names of the fields and of the "
    + "operation, and operationName."

  /// The arguments of the directives of the GraphQL specification, by the
  /// name of the directive, for a call whose schema the agent does not have.
  private static let specifiedDirectiveArguments: [String: Set<String>] = [
    "skip": ["if"], "include": ["if"], "deprecated": ["reason"], "specifiedBy": ["url"],
    "oneOf": [],
  ]

  // MARK: - The document and its variables

  /// The refusal of a parsed document and its variables for a number out of
  /// range or an unknown argument of a directive.
  ///
  /// - Parameters:
  ///   - document: The document.
  ///   - variables: The values of the variables, within the limits of
  ///     ``GraphQLDocumentLimits``.
  ///   - schema: The schema of the endpoint, or `nil` when the caller does not
  ///     have it: then only the directives of the specification are known.
  /// - Returns: The refusal, or `nil`.
  static func refusal(
    in document: Document, variables: [String: Map], schema: GraphQLSchema?
  ) -> GraphQLFieldDenial? {
    let parts = DocumentParts(of: document)
    guard variables.values.allSatisfy(holdsOnlyNumbersInRange),
      parts.values.allSatisfy(isNumberInRange)
    else {
      return GraphQLFieldDenial(code: numberCode, message: numberMessage)
    }
    var known = specifiedDirectiveArguments
    for directive in schema?.directives ?? [] {
      known[directive.name] = Set(directive.args.map(\.name))
    }
    let isDeclared = parts.directives.allSatisfy { directive in
      directive.arguments.allSatisfy { argument in
        known[directive.name.value]?.contains(argument.name.value) == true
      }
    }
    guard isDeclared else {
      return GraphQLFieldDenial(code: directiveArgumentCode, message: directiveArgumentMessage)
    }
    return nil
  }

  /// `true` when each number in a value of a variable is finite, and each
  /// whole number fits ``integers``.
  ///
  /// - Parameter value: The value.
  /// - Returns: `true` when the gate reads each number as it is.
  private static func holdsOnlyNumbersInRange(_ value: Map) -> Bool {
    var unread = [value]
    while let next = unread.popLast() {
      switch next {
      case .number(let number):
        let double = number.doubleValue
        guard double.isFinite, double != double.rounded() || integers.contains(double) else {
          return false
        }
      case .array(let items):
        unread += items
      case .dictionary(let fields):
        unread += fields.values
      case .undefined, .null, .bool, .string:
        continue
      }
    }
    return true
  }

  /// `true` when a literal that is not a list and not an object is no number,
  /// or a number in range.
  ///
  /// - Parameter value: The literal.
  /// - Returns: `false` for an integer that does not fit 32 bits, and for a
  ///   decimal number that is not finite.
  private static func isNumberInRange(_ value: any GraphQL.Value) -> Bool {
    switch value {
    case let int as IntValue:
      Int32(int.value) != nil
    case let float as FloatValue:
      Double(float.value)?.isFinite == true
    default:
      true
    }
  }

  // MARK: - The literals that the library does not check

  /// The refusal of a wrong literal that the validation of the library does
  /// not report.
  ///
  /// The library stops its check at a list literal where no list goes, and at
  /// an object literal where no input object goes. A document with no such
  /// literal gets the full check of the engine, which gives a better error. A
  /// document with one gets here the same check, which goes on past it.
  ///
  /// - Parameters:
  ///   - document: The document, as the name rewrite of the endpoint gives it.
  ///   - schema: The schema of the endpoint.
  /// - Returns: The refusal, or `nil`.
  static func literalRefusal(in document: Document, schema: GraphQLSchema) -> GraphQLFieldDenial? {
    guard !validate(schema: schema, ast: document, rules: [stoppingLiterals]).isEmpty,
      !validate(schema: schema, ast: document, rules: [literalsOfTheirTypes]).isEmpty
    else {
      return nil
    }
    return GraphQLFieldDenial(code: literalCode, message: literalMessage)
  }

  /// A rule that reports each literal at which the library stops its check.
  @Sendable
  private static func stoppingLiterals(context: ValidationContext) -> Visitor {
    Visitor(enter: { node, _, _, _, _ in
      let stops =
        switch node.kind {
        case .listValue:
          context.parentInputType.map { !(nullable($0) is GraphQLList) } ?? false
        case .objectValue:
          !(getNamedType(type: context.inputType) is GraphQLInputObjectType)
        default:
          false
        }
      if stops {
        context.report(error: GraphQLError(message: literalMessage, nodes: [node]))
      }
      return .continue
    })
  }

  /// The rule "values of correct type" of the specification, with the one
  /// change that the library needs: after a literal that it checks as a
  /// whole, it skips the inside of that literal, and goes on with the rest of
  /// the document.
  @Sendable
  private static func literalsOfTheirTypes(context: ValidationContext) -> Visitor {
    Visitor(enter: { node, _, _, _, _ in
      switch node {
      case let list as ListValue:
        guard let type = context.parentInputType, !(nullable(type) is GraphQLList) else {
          return .continue
        }
        checkLeaf(list, context: context)
        return .skip
      case let object as ObjectValue:
        guard let type = getNamedType(type: context.inputType) as? GraphQLInputObjectType else {
          checkLeaf(object, context: context)
          return .skip
        }
        checkFields(of: object, as: type, context: context)
      case let field as ObjectField:
        if context.inputType == nil,
          getNamedType(type: context.parentInputType) is GraphQLInputObjectType
        {
          context.report(error: GraphQLError(message: literalMessage, nodes: [field]))
        }
      case let null as NullValue:
        if context.inputType is GraphQLNonNull {
          context.report(error: GraphQLError(message: literalMessage, nodes: [null]))
        }
      case is EnumValue, is IntValue, is FloatValue, is StringValue, is BooleanValue:
        if let value = node as? any GraphQL.Value {
          checkLeaf(value, context: context)
        }
      default:
        break
      }
      return .continue
    })
  }

  /// A type without its non-null mark.
  ///
  /// - Parameter type: The type.
  /// - Returns: The type inside the mark, or `type`.
  private static func nullable(_ type: any GraphQLType) -> any GraphQLType {
    (type as? GraphQLNonNull)?.ofType ?? type
  }

  /// Reports an input object that does not give each required field, or that
  /// breaks the rule of a `@oneOf` type.
  ///
  /// - Parameters:
  ///   - object: The literal.
  ///   - type: The input object type of its position.
  ///   - context: The context of the validation.
  private static func checkFields(
    of object: ObjectValue, as type: GraphQLInputObjectType, context: ValidationContext
  ) {
    let given = Set(object.fields.map(\.name.value))
    let fields = (try? type.fields()) ?? [:]
    // A field is required when it is not null and has no default.
    let hasEachRequired = fields.allSatisfy { name, field in
      given.contains(name) || !(field.type is GraphQLNonNull) || field.defaultValue != nil
    }
    let isOneOfOne =
      !type.isOneOf || (object.fields.count == 1 && !(object.fields[0].value is NullValue))
    if !hasEachRequired || !isOneOfOne {
      context.report(error: GraphQLError(message: literalMessage, nodes: [object]))
    }
  }

  /// Reports a literal that the scalar or the enum of its position does not
  /// take, and a literal where no scalar and no enum goes.
  ///
  /// - Parameters:
  ///   - value: The literal.
  ///   - context: The context of the validation.
  private static func checkLeaf(_ value: any GraphQL.Value, context: ValidationContext) {
    guard let type = getNamedType(type: context.inputType) else {
      return
    }
    let parsed: Map? =
      if let scalar = type as? GraphQLScalarType {
        try? scalar.parseLiteral(valueAST: value)
      } else if let enumeration = type as? GraphQLEnumType {
        try? enumeration.parseLiteral(valueAST: value)
      } else {
        nil
      }
    if parsed == nil || parsed == .undefined {
      context.report(error: GraphQLError(message: literalMessage, nodes: [value]))
    }
  }

  // MARK: - The variables with no value

  /// The refusal of a document with a field argument that reads a variable
  /// with no value.
  ///
  /// The gate gives its checks the arguments of such a field as the empty
  /// object, also when the variable has a default that the engine then uses.
  /// The agent can correct the variables of a gate that it calls itself
  /// (``variablesForTheGate(_:of:operationName:)``). It cannot do that for a gate inside a
  /// tool, so such a call does not run.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - variables: The values of the variables.
  /// - Returns: The refusal, or `nil`.
  static func variableRefusal(of query: String, variables: [String: Map]) -> GraphQLFieldDenial? {
    guard let document = OverlappingFields.parsed(query) else {
      return unreadable
    }
    let isGiven = DocumentParts(of: document).fieldArgumentValues.allSatisfy { value in
      guard let variable = value as? Variable else {
        return true
      }
      return variables[variable.name.value] != nil
    }
    return isGiven ? nil : GraphQLFieldDenial(code: variableCode, message: variableMessage)
  }

  /// The variables that a gate of the agent gets: for each variable that the
  /// operation that runs declares, the value of the call, else the default of
  /// that operation, else `null`. So a check reads each argument as the engine
  /// uses it. The engine still gets the variables of the call.
  ///
  /// No other operation of the document gives a value: the engine does not
  /// read it, so a default from there would hide the arguments that run.
  ///
  /// - Parameters:
  ///   - variables: The values of the variables of the call.
  ///   - query: The document.
  ///   - operationName: The operation, or `nil`.
  /// - Returns: The variables for the gate, or `nil` when the operation that
  ///   runs is not known (``SelectedOperation``), or a default cannot be read.
  static func variablesForTheGate(
    _ variables: [String: Map], of query: String, operationName: String?
  ) -> [String: Map]? {
    guard let document = OverlappingFields.parsed(query),
      let operation = SelectedOperation.of(document, named: operationName)
    else {
      return nil
    }
    var filled: [String: Map] = [:]
    for definition in operation.variableDefinitions {
      let name = definition.variable.name.value
      if let given = variables[name] {
        filled[name] = given
      } else if let value = definition.defaultValue {
        guard let read = try? valueFromASTUntyped(valueAST: value) else {
          return nil
        }
        filled[name] = read
      } else {
        filled[name] = .null
      }
    }
    return filled
  }

  // MARK: - The reading steps of the gate

  /// The refusal of a call that the gate cannot read. It does each step that
  /// `GraphQLGate.check` does with `try?`: it builds the schema (the schema that
  /// runs the endpoint, or its SDL), selects the
  /// root fields of the operation, and encodes the arguments of each field.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - variables: The variables that the gate gets.
  ///   - operationName: The operation, or `nil`.
  ///   - endpoint: The endpoint of the gate.
  /// - Returns: The refusal, or `nil` when the gate can read the call, and for the composed
  ///   endpoint, whose run does this step for each package.
  static func gateRefusal(
    of query: String, variables: [String: Map], operationName: String?,
    on endpoint: any GraphQLEndpoint
  ) async -> GraphQLFieldDenial? {
    // The composed endpoint holds the schema that its SDL builds, with no default of the schema
    // of a package, so the gate cannot read a field with such a default from it. The composed
    // run gates each package document with the schema of its package, and it refuses a document
    // that the gate cannot read (`GraphQLGate`, `GATE_CANNOT_CHECK`).
    guard !(endpoint is ComposedGraphQLEndpoint) else {
      return nil
    }
    do {
      let fields = try await GraphQLRootFields.select(
        query: query, variables: variables, operationName: operationName,
        schema: try endpoint.executableSchema ?? buildSchema(source: endpoint.schema),
        rules: endpoint.nameRules)
      let encoder = JSONEncoder()
      for field in fields {
        for arguments in [field.parameters()] + field.nestedFields.map(\.arguments) {
          _ = try encoder.encode(arguments)
        }
      }
      return nil
    } catch {
      return unreadable
    }
  }

  // MARK: - A gate that the agent calls

  /// Checks a call with `GraphQLGate`, for a front end of the agent that runs
  /// the gate itself. The gate does not decide a call that it cannot read: the
  /// agent refuses it first. The gate gets the variables of
  /// ``variablesForTheGate(_:of:operationName:)``.
  ///
  /// Run ``OverlappingFields/refusal(of:variables:on:onComparison:)`` before
  /// it.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - variables: The values of the variables of the call.
  ///   - operationName: The operation, or `nil`.
  ///   - endpoint: The endpoint that runs the document.
  ///   - viewer: The viewer that the gate gets.
  ///   - checks: The field checks.
  /// - Returns: The denial, or `nil` when the call can run.
  static func checkWithGate(
    query: String, variables: [String: Map], operationName: String?,
    endpoint: any GraphQLEndpoint, viewer: GraphQLViewer?, checks: [any GraphQLFieldCheck]
  ) async -> GraphQLFieldDenial? {
    guard let filled = variablesForTheGate(variables, of: query, operationName: operationName)
    else {
      return unreadable
    }
    if let refusal = await gateRefusal(
      of: query, variables: filled, operationName: operationName, on: endpoint)
    {
      return refusal
    }
    return await GraphQLGate.check(
      query: query, variables: filled, operationName: operationName, endpoint: endpoint,
      viewer: viewer, checks: checks)
  }

  /// The refusal of a call that the gate cannot read.
  static var unreadable: GraphQLFieldDenial {
    GraphQLFieldDenial(code: unreadableCode, message: unreadableMessage)
  }
}

/// Each value and each directive of a document.
private struct DocumentParts {
  /// Each literal and variable of the document, also each item of a list and
  /// each field of an object.
  private(set) var values: [any GraphQL.Value] = []

  /// Each value inside an argument of a field.
  private(set) var fieldArgumentValues: [any GraphQL.Value] = []

  /// Each directive.
  private(set) var directives: [Directive] = []

  /// Reads a document. No step calls itself, so a deep document does not use
  /// the stack.
  ///
  /// - Parameter document: The document.
  init(of document: Document) {
    var sets: [SelectionSet] = []
    var otherValues: [any GraphQL.Value] = []
    var argumentsOfFields: [any GraphQL.Value] = []
    for definition in document.definitions {
      if let operation = definition as? OperationDefinition {
        directives += operation.directives
        for variable in operation.variableDefinitions {
          directives += variable.directives
          otherValues += [variable.defaultValue].compactMap { $0 }
        }
        sets.append(operation.selectionSet)
      } else if let fragment = definition as? FragmentDefinition {
        directives += fragment.directives
        sets.append(fragment.selectionSet)
      }
    }
    while let set = sets.popLast() {
      for selection in set.selections {
        if let field = selection as? Field {
          directives += field.directives
          argumentsOfFields += field.arguments.map(\.value)
          sets += [field.selectionSet].compactMap { $0 }
        } else if let inline = selection as? InlineFragment {
          directives += inline.directives
          sets.append(inline.selectionSet)
        } else if let spread = selection as? FragmentSpread {
          directives += spread.directives
        }
      }
    }
    otherValues += directives.flatMap(\.arguments).map(\.value)
    fieldArgumentValues = Self.allValues(in: argumentsOfFields)
    values = fieldArgumentValues + Self.allValues(in: otherValues)
  }

  /// Each value of `roots`, with each value inside it.
  ///
  /// - Parameter roots: The values.
  /// - Returns: The values and their parts.
  private static func allValues(in roots: [any GraphQL.Value]) -> [any GraphQL.Value] {
    var unread = roots
    var read: [any GraphQL.Value] = []
    while let value = unread.popLast() {
      read.append(value)
      if let list = value as? ListValue {
        unread += list.values
      } else if let object = value as? ObjectValue {
        unread += object.fields.map(\.value)
      }
    }
    return read
  }
}

import FoundationModelsExtras

enum SecretArgumentRedaction {
  static func redacted(_ argumentsJSON: String) -> String {
    argumentsJSON
  }

  struct FieldCheck: GraphQLFieldCheck {
    let inner: any GraphQLFieldCheck

    init(wrapping inner: any GraphQLFieldCheck) {
      self.inner = inner
    }

    func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
      await inner.check(work)
    }

    func checkUnresolved(_ work: GraphQLUnresolvedFieldWork) async -> GraphQLFieldDenial? {
      await inner.checkUnresolved(work)
    }
  }
}

/// The test support gives the judge that matches no rule (`NoMatchRuleJudgeModel`) as the
/// default judge of `composeStubAgent` and `makeStubAgent`, so each client of the test support
/// sees the judge type with it, from the one product that holds it.
@_exported import FoundationModelsACPAgentTestJudge

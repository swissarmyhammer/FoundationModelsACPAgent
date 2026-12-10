import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The machine figures that the doctor suites give to the components, so no
/// finding depends on the machine the suite runs on.
enum DoctorMachineFigures {
  /// A fit source where each profile of the fixture marketplace fits, so the
  /// memory row passes.
  static let fittingSource = ProfileFitStub.allFit

  /// A free-disk figure far above any download, so the disk row passes.
  static let generousDiskBytes: Int64 = 1_099_511_627_776
}

/// How many findings ``Array/singleFinding(_:sourceLocation:)`` accepts.
private let singleFindingCount = 1

extension Array where Element == HealthCheck {
  /// The findings that carry `status`.
  ///
  /// - Parameter status: The status to keep.
  /// - Returns: The findings that carry `status`, in order.
  func findings(_ status: HealthStatus) -> [HealthCheck] {
    filter { $0.status == status }
  }

  /// The one finding that carries `status`. The helper asserts that there is
  /// exactly one such finding.
  ///
  /// - Parameters:
  ///   - status: The status to keep.
  ///   - sourceLocation: The test line a failure is reported at.
  /// - Returns: The finding.
  /// - Throws: The `#require` failure when no finding carries `status`.
  func singleFinding(
    _ status: HealthStatus, sourceLocation: SourceLocation = #_sourceLocation
  ) throws -> HealthCheck {
    let matches = findings(status)
    #expect(matches.count == singleFindingCount, sourceLocation: sourceLocation)
    return try #require(matches.first, sourceLocation: sourceLocation)
  }

  /// Asserts that no finding is a warning.
  ///
  /// - Parameter sourceLocation: The test line a failure is reported at.
  func expectNoWarning(sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(findings(.warning).isEmpty, sourceLocation: sourceLocation)
  }
}

extension StubModelResolver {
  /// A lookup table that finds every reference of `references` and the
  /// MTP drafter of each, each one already in the cache. Two slots can name the same model (the
  /// `standard` and `flash` defaults do), so a reference can come twice;
  /// it gets one entry.
  ///
  /// - Parameter references: The references the table names.
  /// - Returns: The table.
  static func foundLookups(of references: [ModelRef]) -> [String: ModelLookup] {
    let withDrafters = references.flatMap { [$0] + ($0.drafter.map { [$0] } ?? []) }
    return Dictionary(
      withDrafters.map { ($0.stringValue, ModelLookup.found(downloadBytes: 0)) },
      uniquingKeysWith: { first, _ in first })
  }
}

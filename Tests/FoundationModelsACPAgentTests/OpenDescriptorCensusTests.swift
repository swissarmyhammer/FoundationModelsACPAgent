import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

/// The census of the open descriptors that a failed spawn of a test gives (card ^7jvqgkr).
@Suite struct OpenDescriptorCensusTests {
  /// The highest descriptor of the census is at least the number of a pipe that is open now.
  @Test func theHighestDescriptorIsAtLeastTheNumberOfAnOpenPipe() throws {
    let pipe = Pipe()

    let census = try #require(OpenDescriptorCensus.ofThisProcess())

    #expect(census.highest >= pipe.fileHandleForReading.fileDescriptor)
    try pipe.fileHandleForReading.close()
    try pipe.fileHandleForWriting.close()
  }

  /// A census with a descriptor at `OPEN_MAX` or more names that cause.
  @Test func aDescriptorBeyondTheSpawnLimitIsNamedAsTheCause() {
    let census = OpenDescriptorCensus(count: 10_300, highest: 10_299)

    #expect(census.description.contains("OPEN_MAX"))
  }

  /// A census below the limit does not name that cause.
  @Test func aDescriptorBelowTheSpawnLimitIsNotNamedAsTheCause() {
    let census = OpenDescriptorCensus(count: 12, highest: 40)

    #expect(!census.description.contains("OPEN_MAX"))
  }
}

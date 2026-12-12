import Foundation
import FoundationModelsACPAgent
import Marketplace

/// A listing of the default profiles with a fixed answer
/// (``DefaultProfileListing``), in place of the read of FoundationModelsMarketplaces.
///
/// A test gives it to ``SettingsFolders`` or to a composition, so the choice
/// of the fallback profile reads a list with no marketplace read.
public struct FakeDefaultProfileListing: DefaultProfileListing {
  /// The error of a listing that fails: the list of the marketplace names a
  /// profile that has no file.
  public struct UnknownProfile: Error, Equatable {
    /// The id that has no file.
    public let id: String

    /// Makes the error.
    ///
    /// - Parameter id: The id that has no file.
    public init(id: String) {
      self.id = id
    }
  }

  /// The ids of the answer, from the largest profile to the smallest.
  public let ids: [String]

  /// The id that makes the read throw ``UnknownProfile``, or `nil` for a read
  /// that does not throw.
  public let unknownId: String?

  /// Makes a listing.
  ///
  /// - Parameters:
  ///   - ids: The ids of the answer.
  ///   - unknownId: The id that makes the read throw, or `nil` (the default).
  public init(_ ids: [String], unknownId: String? = nil) {
    self.ids = ids
    self.unknownId = unknownId
  }

  /// The listing of the fixture marketplace: its `defaultProfiles` list
  /// (``ProfileMarketplaceFixture/profileNames``).
  public static let fixture = FakeDefaultProfileListing(ProfileMarketplaceFixture.profileNames)

  /// The ids of ``ids``, each with its file in the `profiles` folder of the
  /// fixture marketplace.
  ///
  /// - Parameters:
  ///   - sources: The marketplace list. The answer does not read it.
  ///   - projectRoot: The folder of the project, or `nil`.
  /// - Returns: The files.
  /// - Throws: ``UnknownProfile`` when ``unknownId`` is set.
  public func defaultProfiles(of sources: [MarketplaceSource], projectRoot: URL?) throws
    -> [ProfileMarketplaceFile]
  {
    if let unknownId {
      throw UnknownProfile(id: unknownId)
    }
    let folder = ProfileMarketplaceFixture.folder.appendingPathComponent(
      ProfileLayers.folderName, isDirectory: true)
    return ids.map { id in
      ProfileMarketplaceFile(
        id: id,
        url: folder.appendingPathComponent("\(id).\(ProfileLayers.fileExtension)", isDirectory: false))
    }
  }
}

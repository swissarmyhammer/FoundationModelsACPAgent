import Foundation
import FoundationModelsExtras
import FoundationModelsRouter

/// The `doctor` component of the profile (cli-plan.md §5.12, row 2): each
/// model reference is well formed, each one resolves at Hugging Face, the
/// cache state says whether the next run downloads, the fit report of the
/// profile says that it fits the machine, the free disk covers the
/// download, and a slot that names an MTP build warns.
///
/// Every fact from outside is injected: a ``ModelResolver`` for the Hub
/// and the cache, the fit source of the profile, and the free disk. So no unit
/// test asks the network, no unit test reads the model cache, and no
/// finding changes from one host to the next. Every resolver call runs
/// under ``resolveTimeoutSeconds``, so one repository that stopped
/// answering cannot hold the whole report.
///
/// Nothing here throws. A reference that does not resolve is one finding
/// with the ``HealthStatus/error`` status, and a Hub that cannot be
/// reached is one with the ``HealthStatus/warning`` status: an offline
/// machine with a warm cache still works.
public struct ProfileDoctor: Doctorable {
  // MARK: - Constants

  /// The group every finding of this component belongs to.
  public static let category = "profile"

  /// How long one resolver call may take, in seconds.
  ///
  /// A lookup asks a network endpoint, so it is never instant; and
  /// `doctor` must print its table even when the Hub stops answering.
  /// This is the bound both statements meet.
  public static let resolveTimeoutSeconds = 5.0

  /// The bytes of one gigabyte, as every figure of this component is
  /// stated.
  private static let bytesPerGigabyte: Int64 = 1_073_741_824

  /// How a figure in gigabytes is written.
  private static let gigabyteFormat = "%.1f GB"

  /// The number of parts a well formed reference has: the owner and the
  /// name.
  private static let wellFormedPartCount = 2

  /// The mark of a repository that carries an MTP draft head.
  private static let mtpMark = "-MTP-"

  /// The command a fix tells a person to run. It mirrors the `config
  /// edit` subcommand of the CLI, which this module cannot name.
  private static let editCommand = "acp-agent config edit"

  /// The check that states the fit of the profile on the machine.
  private static let memoryCheckName = "the profile memory fit"

  /// The check that states the free disk.
  private static let diskCheckName = "the free disk"

  /// The fix of a model of the profile that does not resolve or does not
  /// load: the user selects a different profile, or edits the profile file.
  private static let selectFix =
    "select a different profile with \"profile: <name>\" in \(ConfigurationLoader.configFileName), "
    + "with \(editCommand), or change the models of the profile file"

  /// The key of one slot in the rows: the name of the profile, then the
  /// slot, for example `large.standard`.
  ///
  /// - Parameters:
  ///   - slot: The slot to name.
  ///   - profile: The name of the profile.
  /// - Returns: The key.
  private static func key(ofSlot slot: ModelSlot, in profile: String) -> String {
    profile + LoadedConfiguration.keyPathSeparator + slot.rawValue
  }

  // MARK: - Stored state

  /// The profile whose models the checks read: the profile that
  /// `profile` selects. It has no definition when no file of it was read.
  private let profile: ProfileConfiguration

  /// How the checks reach the Hub and the model cache.
  private let resolver: any ModelResolver

  /// The error of each profile file of the layers that does not decode.
  private let fileErrors: [ProfileFileError]

  /// The source of the fit of the profile on the machine.
  private let fitSource: any ProfileFitEstimating

  /// The fallback profile of the loader (``ConfigurationLoader/fallbackProfileName``),
  /// which the fix of a profile that does not fit names, or `nil`.
  private let fallbackProfileName: String?

  /// The free disk of the model cache, in bytes.
  private let freeDiskBytes: Int64

  /// How long one resolver call may take, in seconds.
  public let timeoutSeconds: Double

  // MARK: - Doctorable

  /// What this component is called in the doctor report.
  public let doctorName = ProfileDoctor.category

  /// The group its findings belong to.
  public let doctorCategory = ProfileDoctor.category

  /// Makes the component over one configuration, one resolver, the fit
  /// source and the free disk.
  ///
  /// - Parameters:
  ///   - configuration: The resolved configuration.
  ///   - resolver: How the checks reach the Hub and the cache.
  ///   - fitSource: The source of the fit of the profile on the machine.
  ///   - freeDiskBytes: The free disk of the model cache, in bytes.
  ///   - timeoutSeconds: How long one resolver call may take. The
  ///     default is ``resolveTimeoutSeconds``.
  ///   - fileErrors: The error of each profile file of the layers that does
  ///     not decode (``ProfileLayers/list(cwd:)``). Each one is a finding.
  ///     The default is none.
  ///   - defaultProfile: The choice of the default profile, whose
  ///     profile the fix of a profile that does not fit names.
  ///     The default is ``DefaultProfileChoice/noDefaultProfile``: the fix
  ///     then names no profile.
  public init(
    configuration: AgentConfiguration, resolver: any ModelResolver,
    fitSource: any ProfileFitEstimating, freeDiskBytes: Int64,
    timeoutSeconds: Double = ProfileDoctor.resolveTimeoutSeconds,
    fileErrors: [ProfileFileError] = [], defaultProfile: DefaultProfileChoice = .noDefaultProfile
  ) {
    self.init(
      selected: configuration.profile, resolver: resolver, fitSource: fitSource,
      freeDiskBytes: freeDiskBytes, timeoutSeconds: timeoutSeconds, fileErrors: fileErrors,
      defaultProfile: defaultProfile)
  }

  /// Makes the component over one profile, one resolver, the fit source
  /// and the free disk.
  ///
  /// - Parameters:
  ///   - profile: The profile whose models the checks read.
  ///   - resolver: How the checks reach the Hub and the cache.
  ///   - fitSource: The source of the fit of the profile on the machine.
  ///   - freeDiskBytes: The free disk of the model cache, in bytes.
  ///   - timeoutSeconds: How long one resolver call may take. The
  ///     default is ``resolveTimeoutSeconds``.
  ///   - fileErrors: The error of each profile file that does not decode.
  ///     The default is none.
  public init(
    profile: ProfileDefinition, resolver: any ModelResolver,
    fitSource: any ProfileFitEstimating, freeDiskBytes: Int64,
    timeoutSeconds: Double = ProfileDoctor.resolveTimeoutSeconds,
    fileErrors: [ProfileFileError] = []
  ) {
    self.init(
      selected: ProfileConfiguration(definition: profile), resolver: resolver,
      fitSource: fitSource, freeDiskBytes: freeDiskBytes, timeoutSeconds: timeoutSeconds,
      fileErrors: fileErrors, defaultProfile: .noDefaultProfile)
  }

  /// Makes the component over one profile section, one resolver, the fit
  /// source and the free disk.
  ///
  /// - Parameters:
  ///   - selected: The profile section, which has no definition when no
  ///     file of the profile was read.
  ///   - resolver: How the checks reach the Hub and the cache.
  ///   - fitSource: The source of the fit of the profile.
  ///   - freeDiskBytes: The free disk of the model cache, in bytes.
  ///   - timeoutSeconds: How long one resolver call may take.
  ///   - fileErrors: The error of each profile file that does not decode.
  ///   - defaultProfile: The choice of the default profile, whose
  ///     profile the fix of a profile that does not fit names.
  private init(
    selected: ProfileConfiguration, resolver: any ModelResolver,
    fitSource: any ProfileFitEstimating, freeDiskBytes: Int64, timeoutSeconds: Double,
    fileErrors: [ProfileFileError], defaultProfile: DefaultProfileChoice
  ) {
    self.profile = selected
    self.resolver = resolver
    self.fileErrors = fileErrors
    self.fitSource = fitSource
    self.fallbackProfileName = defaultProfile.name
    self.freeDiskBytes = freeDiskBytes
    self.timeoutSeconds = timeoutSeconds
  }

  /// Reports the row of a profile with no file, or the rows of each slot
  /// reference in slot order, then the memory row of a profile with a file
  /// and the disk row, then one row for each profile file that does not
  /// decode.
  ///
  /// - Returns: The findings, in that order.
  public func runHealthChecks() async -> [HealthCheck] {
    let references = slotReferences
    let lookups = await lookUps(of: references)
    let rows = references.enumerated().flatMap { position, entry in
      Self.checks(of: entry, lookup: lookups[position])
    }
    return availabilityChecks + rows + (await memoryChecks) + [diskCheck(lookups: lookups)]
      + fileErrors.map(Self.check(of:))
  }

  // MARK: - A profile with no file

  /// The check that states a profile with no file.
  private static let availabilityCheckName = "the selected profile"

  /// The row of a profile with no file: one error with the message of
  /// ``ProfileResolutionError``, the error the agent stops with at its
  /// launch, and the fix of ``ProfileChoices/advice`` when the loader gave
  /// the choices. The agent has no compiled profile to check in its place
  /// (D226). A profile with a file has no such row.
  private var availabilityChecks: [HealthCheck] {
    guard profile.isUnavailable else {
      return []
    }
    let error = ProfileResolutionError.unavailable(name: profile.name, choices: profile.choices)
    return [
      .error(
        name: Self.availabilityCheckName, message: error.description,
        fix: profile.choices?.advice ?? Self.selectFix, category: Self.category)
    ]
  }

  // MARK: - The profile files

  /// The check that states one profile file that does not decode.
  private static let fileCheckName = "the profile files"

  /// The fix of a profile file that does not decode.
  private static let fileFix =
    "correct the file, or delete it with acp-agent profiles delete <name>"

  /// The finding of one profile file that does not decode. The selected
  /// profile does not load at all with a bad file, and the configuration
  /// component reports that as an error; this finding names each bad
  /// file, also one that no setting selects.
  ///
  /// - Parameter error: The error of the file.
  /// - Returns: A finding with the ``HealthStatus/warning`` status.
  private static func check(of error: ProfileFileError) -> HealthCheck {
    .warning(name: fileCheckName, message: error.description, fix: fileFix, category: category)
  }

  // MARK: - The slots

  /// One model reference, and the slot that names it.
  private struct SlotReference {
    /// The dotted key path of the slot, or of the drafter of the slot.
    let key: String

    /// The reference the slot names.
    let reference: ModelRef

    /// Whether the reference is the MTP drafter of a slot reference, and
    /// not a model of the slot.
    let isDrafter: Bool
  }

  /// The key that names the drafter of a slot reference, below the key of
  /// the slot.
  private static let drafterKey = "drafter"

  /// What stands between the keys of the slots that name one reference.
  private static let sharedKeySeparator = ", "

  /// Every reference of every slot, in slot order and then in preference
  /// order. The MTP drafter of a reference comes after it, under the key
  /// `<slot>.drafter`: a drafter is a checkpoint of its own, which must
  /// resolve and which the next run downloads.
  ///
  /// A reference that several slots name comes once, at its first place,
  /// under the keys of all those slots. The `standard` and `flash` defaults
  /// name one model: it is checked once, and its download counts once.
  private var slotReferences: [SlotReference] {
    guard let profile = profile.definition else {
      return []
    }
    let slots = ModelSlot.allCases.map { slot in
      (Self.key(ofSlot: slot, in: profile.name), slot.candidates(in: profile))
    }
    let named = slots.flatMap { key, references in
      references.flatMap { reference in
        [SlotReference(key: key, reference: reference, isDrafter: false)]
          + (reference.drafter.map {
            [
              SlotReference(
                key: key + LoadedConfiguration.keyPathSeparator + Self.drafterKey,
                reference: $0, isDrafter: true)
            ]
          } ?? [])
      }
    }
    var order: [String] = []
    var keys: [String: [String]] = [:]
    var first: [String: SlotReference] = [:]
    for entry in named {
      let text = entry.reference.stringValue
      if first[text] == nil {
        order.append(text)
        first[text] = entry
      }
      if !(keys[text, default: []].contains(entry.key)) {
        keys[text, default: []].append(entry.key)
      }
    }
    return order.compactMap { text in
      first[text].map {
        SlotReference(
          key: keys[text, default: [$0.key]].joined(separator: Self.sharedKeySeparator),
          reference: $0.reference, isDrafter: $0.isDrafter)
      }
    }
  }

  // MARK: - The lookups

  /// The lookup of each well formed reference, by its position in
  /// `references`.
  ///
  /// A malformed reference is never looked up: the shape check has
  /// already refused it, and the Hub would only refuse it a second time.
  ///
  /// The references are looked up together, so one slow repository does
  /// not add its wait to the next one.
  ///
  /// - Parameter references: The references of every slot.
  /// - Returns: The lookups, by position.
  private func lookUps(of references: [SlotReference]) async -> [Int: ModelLookup] {
    await withTaskGroup(of: (Int, ModelLookup).self) { group in
      for (position, entry) in references.enumerated()
      where Self.isWellFormed(entry.reference) && !ModelReferenceFormat.isLocalPath(entry.reference)
      {
        group.addTask { (position, await self.lookUp(entry.reference)) }
      }
      var byPosition: [Int: ModelLookup] = [:]
      for await (position, lookup) in group {
        byPosition[position] = lookup
      }
      return byPosition
    }
  }

  /// Looks up one reference under ``timeoutSeconds``.
  ///
  /// - Parameter reference: The reference to look up.
  /// - Returns: What the lookup gave, or ``ModelLookup/noAnswer``.
  private func lookUp(_ reference: ModelRef) async -> ModelLookup {
    await ProbeTimeout.run(seconds: timeoutSeconds, timedOut: .noAnswer) {
      await resolver.lookUp(reference)
    }
  }

  // MARK: - The rows of one reference

  /// The rows of one slot reference: its shape, and — when the shape
  /// passes — its resolution, its cache state and its MTP head.
  ///
  /// - Parameters:
  ///   - entry: The reference and the slot that names it.
  ///   - lookup: What the lookup of that reference gave, or `nil` when
  ///     the shape check refused it.
  /// - Returns: The rows of that reference.
  private static func checks(
    of entry: SlotReference, lookup: ModelLookup?
  ) -> [HealthCheck] {
    let text = entry.reference.stringValue
    if ModelReferenceFormat.isLocalPath(entry.reference) {
      return [localCheck(of: entry, text: text)]
    }
    guard isWellFormed(entry.reference) else {
      return [shapeFailure(of: entry, text: text)]
    }
    return [shapePass(of: entry, text: text)]
      + resolveChecks(of: entry, text: text, lookup: lookup)
      + mtpChecks(of: entry, text: text)
  }

  // MARK: - A local folder

  /// The row of a reference that names a folder on the disk. The Hub is
  /// not asked: the folder must exist, must hold a model, and must not
  /// have an `@`, which Router reads as a revision.
  ///
  /// - Parameters:
  ///   - entry: The reference and the slot that names it.
  ///   - text: The reference as a person reads it.
  /// - Returns: The row.
  private static func localCheck(of entry: SlotReference, text: String) -> HealthCheck {
    let name = "\(entry.key): the local model \(text)"
    let fix = selectFix
    guard ModelReferenceFormat.parts(of: entry.reference).revision == nil else {
      return .error(
        name: name, message: "\(text) has an @, which is read as a revision", fix: fix,
        category: category)
    }
    let directory = ModelReferenceFormat.localDirectory(of: entry.reference)
    guard let format = ModelReferenceFormat.localFormat(of: directory) else {
      return .error(
        name: name, message: "\(directory.path) is not a folder that holds a model",
        fix: fix, category: category)
    }
    let kind = format == .coreML ? "Core ML" : "MLX"
    return .ok(
      name: name, message: "\(directory.path) holds a \(kind) model; nothing to download",
      category: category)
  }

  // MARK: - The shape

  /// Whether one reference is `owner/name`, with no empty part and no
  /// white space.
  ///
  /// A pinned revision is taken off first: `owner/name@rev` is well
  /// formed, and the revision is the Hub's business and not this
  /// check's.
  ///
  /// - Parameter reference: The reference to test.
  /// - Returns: `true` when the reference is well formed.
  private static func isWellFormed(_ reference: ModelRef) -> Bool {
    let text = reference.stringValue
    guard !text.contains(where: \.isWhitespace) else {
      return false
    }
    let repo = ModelReferenceFormat.parts(of: reference).repo
    let parts = repo.split(
      separator: ModelReferenceFormat.ownerSeparator, omittingEmptySubsequences: false)
    return parts.count == wellFormedPartCount && parts.allSatisfy { !$0.isEmpty }
  }

  /// The row of a reference whose shape passes.
  ///
  /// - Parameters:
  ///   - entry: The reference and the slot that names it.
  ///   - text: The reference as a person reads it.
  /// - Returns: The row.
  private static func shapePass(of entry: SlotReference, text: String) -> HealthCheck {
    .ok(
      name: "\(entry.key): the shape of \(text)",
      message: "\(text) is a well formed owner/name reference", category: category)
  }

  /// The row of a reference whose shape does not pass.
  ///
  /// - Parameters:
  ///   - entry: The reference and the slot that names it.
  ///   - text: The reference as a person reads it.
  /// - Returns: The row.
  private static func shapeFailure(of entry: SlotReference, text: String) -> HealthCheck {
    .error(
      name: "\(entry.key): the shape of \(text)",
      message: "\(text) is not a well formed owner/name reference",
      fix: selectFix,
      category: category)
  }

  // MARK: - The resolution and the cache state

  /// The resolve row of one reference, and its cache row when the Hub
  /// found it.
  ///
  /// - Parameters:
  ///   - entry: The reference and the slot that names it.
  ///   - text: The reference as a person reads it.
  ///   - lookup: What the lookup gave. It is `nil` only when no task was
  ///     started for this reference, which the shape check has already
  ///     reported.
  /// - Returns: The rows.
  private static func resolveChecks(
    of entry: SlotReference, text: String, lookup: ModelLookup?
  ) -> [HealthCheck] {
    let name = "\(entry.key): \(text) at Hugging Face"
    switch lookup {
    case .found(let downloadBytes):
      return [
        .ok(name: name, message: "\(text) is at Hugging Face", category: category),
        cacheCheck(of: entry, text: text, downloadBytes: downloadBytes),
      ]
    case .notFound:
      return [
        .error(
          name: name, message: "Hugging Face has no repository \(text)",
          fix: selectFix,
          category: category)
      ]
    case .unreachable(let reason):
      return [
        .warning(
          name: name,
          message: "Hugging Face could not be reached for \(text): \(reason)",
          fix: offlineFix, category: category)
      ]
    case .noAnswer, .none:
      return [
        .warning(
          name: name,
          message: "\(text) did not answer in \(resolveTimeoutSeconds) seconds",
          fix: offlineFix, category: category)
      ]
    }
  }

  /// The fix of a Hub that did not answer: the network is what a person
  /// controls, and a model already in the cache still loads.
  private static let offlineFix =
    "connect this machine to the network and run doctor again; a model that is "
    + "already in the model cache still loads offline"

  /// The cache row of one reference: whether the next run downloads.
  ///
  /// - Parameters:
  ///   - entry: The reference and the slot that names it.
  ///   - text: The reference as a person reads it.
  ///   - downloadBytes: What the next run must still download.
  /// - Returns: The row.
  private static func cacheCheck(
    of entry: SlotReference, text: String, downloadBytes: Int64
  ) -> HealthCheck {
    let name = "\(entry.key): \(text) on disk"
    guard downloadBytes > 0 else {
      return .ok(
        name: name,
        message: "\(text) is already in the model cache, so the next run "
          + "downloads nothing", category: category)
    }
    return .ok(
      name: name,
      message: "\(text) is not in the model cache, so the next run downloads "
        + gigabytes(downloadBytes), category: category)
  }

  // MARK: - The MTP head

  /// The MTP row of one reference, and no row at all when the reference
  /// names no MTP build, names its drafter, or is itself a drafter.
  ///
  /// Router loads a drafter only when the reference names one. An MTP
  /// build with no drafter thus decodes plain: the download is larger and
  /// the speed is the same.
  ///
  /// - Parameters:
  ///   - entry: The reference and the slot that names it.
  ///   - text: The reference as a person reads it.
  /// - Returns: The one row, or no row.
  private static func mtpChecks(of entry: SlotReference, text: String) -> [HealthCheck] {
    guard text.contains(mtpMark), !entry.isDrafter, entry.reference.drafter == nil else {
      return []
    }
    return [
      .warning(
        name: "\(entry.key): the MTP head of \(text)",
        message: "\(text) is an MTP build, and \(entry.key) names no drafter, so "
          + "Router decodes it plain: the download is larger and the speed is the same",
        fix: selectFix,
        category: category)
    ]
  }

  // MARK: - The memory fit

  /// The memory row of a profile with a file: the fit report of the
  /// profile on the machine (``ProfileFitEstimating/fitReport(of:)``). A
  /// profile that fits is one `ok` row that states the bytes that it needs
  /// of the budget. A profile that does not fit is one error with the reason
  /// of the report, the bytes that it needs, or why its need is not known
  /// (``ProfileFitReport/unknownNeedReason``). A profile with no file has no memory row: its
  /// availability row is the error.
  private var memoryChecks: [HealthCheck] {
    get async {
      guard let definition = profile.definition else {
        return []
      }
      return [memoryCheck(of: await fitSource.fitReport(of: definition))]
    }
  }

  /// The memory row of one fit report.
  ///
  /// - Parameter report: The fit report of the selected profile.
  /// - Returns: The row.
  private func memoryCheck(of report: ProfileFitReport) -> HealthCheck {
    let needs = report.requiredBytes.map {
      "the profile needs \(Self.gigabytes($0)) of the budget of \(Self.gigabytes(report.budgetBytes))"
    }
    guard report.fits else {
      let reason = report.failure ?? "the profile does not fit the budget of this machine"
      let unknownNeed = report.unknownNeedReason.map { "the need of the profile is not known: \($0.text)" }
      return .error(
        name: Self.memoryCheckName,
        message: [reason, needs, unknownNeed].compactMap { $0 }.joined(separator: "; "),
        fix: smallerProfileFix, category: Self.category)
    }
    return .ok(
      name: Self.memoryCheckName,
      message: needs ?? "the profile fits the budget of \(Self.gigabytes(report.budgetBytes))",
      category: Self.category)
  }

  /// The fix of a profile that does not fit: select the fallback profile of
  /// the loader, which is the first default profile that fits. With no
  /// fallback profile, or when the fallback profile is the selected profile,
  /// the fix is ``selectFix``.
  private var smallerProfileFix: String {
    guard let fallbackProfileName, fallbackProfileName != profile.name else {
      return Self.selectFix
    }
    return "set \"profile: \(fallbackProfileName)\" in \(ConfigurationLoader.configFileName), "
      + "with \(Self.editCommand)"
  }

  // MARK: - The free disk

  /// The row of the free disk against what the next run must still
  /// download.
  ///
  /// - Parameter lookups: What every lookup gave, by position.
  /// - Returns: The row.
  private func diskCheck(lookups: [Int: ModelLookup]) -> HealthCheck {
    let needed = Self.downloadBytes(of: lookups)
    guard needed > 0 else {
      return .ok(
        name: Self.diskCheckName,
        message: "every model is in the model cache, so the next run downloads "
          + "nothing", category: Self.category)
    }
    let message =
      "the next run downloads \(Self.gigabytes(needed)), and "
      + "\(Self.gigabytes(freeDiskBytes)) is free"
    guard needed > freeDiskBytes else {
      return .ok(name: Self.diskCheckName, message: message, category: Self.category)
    }
    return .error(
      name: Self.diskCheckName, message: message, fix: diskFix,
      category: Self.category)
  }

  /// What every found reference must still download, in bytes.
  ///
  /// - Parameter lookups: What every lookup gave, by position.
  /// - Returns: The bytes.
  private static func downloadBytes(of lookups: [Int: ModelLookup]) -> Int64 {
    lookups.values.reduce(0) { total, lookup in
      guard case .found(let downloadBytes) = lookup else {
        return total
      }
      return total + downloadBytes
    }
  }

  /// The fix of a volume that is too small: make space, or select the
  /// smaller profile with the same step as ``smallerProfileFix``.
  private var diskFix: String {
    "make space on the volume of the model cache, or " + smallerProfileFix
  }

  // MARK: - The shared shapes

  /// One figure of bytes as a person reads it, in gigabytes.
  ///
  /// - Parameter bytes: The figure to write.
  /// - Returns: The text.
  private static func gigabytes(_ bytes: Int64) -> String {
    String(format: gigabyteFormat, Double(bytes) / Double(bytesPerGigabyte))
  }
}

import FoundationModelsRouter

/// The fit of one profile against the memory budget of the machine, as the
/// `models` endpoint shows it. It downloads no model and loads no model.
///
/// Router's `ProfileFitEstimate` (``init(_:)``) gives it in an agent. A test
/// makes one with ``init(fits:requiredBytes:contextTokens:budgetBytes:failure:unknownNeedReason:)``,
/// because Router's type has no public initializer.
public struct ProfileFitReport: Sendable, Equatable {
  /// Why the estimate cannot compute the bytes that a profile needs.
  public enum UnknownNeedReason: Sendable, Equatable {
    /// The estimate cannot size this model: its sizing metadata was not
    /// read, or it does not give a value that the fit needs.
    case modelNotSized(ModelRef)

    /// The profile names no candidate for this slot.
    case noCandidate(ModelSlot)

    /// The task was cancelled before the estimate was complete.
    case cancelled

    /// The Router that estimates the fit cannot be built
    /// (``DeferredRouterFitSource``).
    case routerUnavailable

    /// The reason of a Router estimate.
    ///
    /// - Parameter reason: The reason of `ProfileFitEstimate`.
    init(_ reason: ProfileFitEstimate.UnknownNeedReason) {
      switch reason {
      case .modelNotSized(let model): self = .modelNotSized(model)
      case .noCandidate(let slot): self = .noCandidate(slot)
      case .cancelled: self = .cancelled
      }
    }

    /// The code of the reason, as the `models` endpoint gives it, for
    /// example `MODEL_NOT_SIZED`.
    public var code: String {
      switch self {
      case .modelNotSized: "MODEL_NOT_SIZED"
      case .noCandidate: "NO_CANDIDATE"
      case .cancelled: "CANCELLED"
      case .routerUnavailable: "ROUTER_UNAVAILABLE"
      }
    }

    /// The reason for a person.
    public var text: String {
      switch self {
      case .modelNotSized(let model): "the model \(model.stringValue) cannot be sized"
      case .noCandidate(let slot): "the profile names no model for the slot \(slot.rawValue)"
      case .cancelled: "the estimate was cancelled"
      case .routerUnavailable: "the Router that estimates the fit cannot be built"
      }
    }
  }

  /// True when the profile fits the budget.
  public let fits: Bool

  /// The bytes that the profile needs at ``contextTokens``. For a profile
  /// that does not fit, it is the smallest budget from which the fit
  /// succeeds, more than ``budgetBytes``. `nil` only when the estimate
  /// cannot compute the bytes: ``unknownNeedReason`` then tells why.
  public let requiredBytes: Int64?

  /// The context window of ``requiredBytes``, in tokens: the window of the
  /// fit for a profile that fits, the smallest window that the fit search
  /// tries for a profile that does not fit. `nil` when ``requiredBytes`` is
  /// `nil`.
  public let contextTokens: Int?

  /// The memory budget of the machine, in bytes.
  public let budgetBytes: Int64

  /// The readable reason when the profile does not fit, when a candidate
  /// could not be sized, or when the estimate was cancelled; else `nil`.
  public let failure: String?

  /// Why the estimate cannot compute ``requiredBytes``, or `nil` when
  /// ``requiredBytes`` has a value.
  public let unknownNeedReason: UnknownNeedReason?

  /// Makes a report.
  ///
  /// - Parameters:
  ///   - fits: True when the profile fits the budget.
  ///   - requiredBytes: The bytes that the profile needs, or `nil`.
  ///   - contextTokens: The context window of the bytes, or `nil`.
  ///   - budgetBytes: The memory budget of the machine.
  ///   - failure: The readable reason of a failure, or `nil`.
  ///   - unknownNeedReason: Why the bytes are not known, or `nil` (the
  ///     default).
  public init(
    fits: Bool, requiredBytes: Int64?, contextTokens: Int? = nil, budgetBytes: Int64,
    failure: String? = nil, unknownNeedReason: UnknownNeedReason? = nil
  ) {
    self.fits = fits
    self.requiredBytes = requiredBytes
    self.contextTokens = contextTokens
    self.budgetBytes = budgetBytes
    self.failure = failure
    self.unknownNeedReason = unknownNeedReason
  }

  /// The report of a Router estimate.
  ///
  /// - Parameter estimate: The estimate of `Router.estimateFit(of:)`.
  public init(_ estimate: ProfileFitEstimate) {
    self.init(
      fits: estimate.fits, requiredBytes: estimate.requiredBytes,
      contextTokens: estimate.contextTokens, budgetBytes: estimate.budgetBytes,
      failure: estimate.failure, unknownNeedReason: estimate.unknownNeedReason.map(UnknownNeedReason.init))
  }
}

/// A source of the fit of a profile: a `Router` (`Router.estimateFit(of:)`),
/// or a stub in a test. The `models` endpoint reads it for
/// `Query.profiles`. A host that shows the list before the agent exists
/// gives its router, which needs no resolved profile.
public protocol ProfileFitEstimating: Sendable {
  /// The fit of a profile against the memory budget of the machine. It
  /// downloads no model and loads no model.
  ///
  /// - Parameter profile: The profile.
  /// - Returns: The report.
  func fitReport(of profile: ProfileDefinition) async -> ProfileFitReport
}

extension Router: ProfileFitEstimating {
  /// The fit of a profile, from `estimateFit(of:)`.
  ///
  /// - Parameter profile: The profile.
  /// - Returns: The report.
  public func fitReport(of profile: ProfileDefinition) async -> ProfileFitReport {
    ProfileFitReport(await estimateFit(of: profile))
  }
}

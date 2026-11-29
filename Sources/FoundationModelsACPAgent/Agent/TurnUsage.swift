import FoundationModelsACP
import FoundationModelsRouter

/// The model facts of one turn (task ^kv57f15): the model repo, the slot
/// and the reasoning effort level that the prompt generates with.
///
/// A fact that is not known is `nil`, and the `"sah/turnUsage"` value then
/// has no field for it (``TurnUsage/meta(of:duration:)``).
struct TurnModel: Sendable, Equatable {
  /// The model repo of the slot in use, for example
  /// `mlx-community/Qwen3.8-27B-8bit`, or `nil` when it is not known.
  var model: String?

  /// The name of the slot in use, for example `standard`, or `nil` when it
  /// is not known.
  var slot: String?

  /// The reasoning effort level of the session, or `nil` for a model with no
  /// levels.
  var effort: String?
}

/// The generation facts of one turn, summed over the `generationCall`
/// reports of the turn (task ^kv57f15).
///
/// The end of a turn sends these facts to the client in the `_meta` of one
/// whole-message `agent_message`, under the key ``metaKey``. All numbers
/// are integers, and all times are in milliseconds. A fact that is not known
/// has no field: never `null`, and never 0.
struct TurnUsage: Sendable, Equatable {
  /// The `_meta` key that holds the generation facts of a turn.
  static let metaKey = "sah/turnUsage"

  /// The milliseconds in one second.
  private static let millisecondsPerSecond = 1_000.0

  /// The attoseconds in one millisecond.
  private static let attosecondsPerMillisecond = 1e15

  /// The field names of the `"sah/turnUsage"` object.
  private enum Field {
    /// The model repo of the slot in use.
    static let model = "model"

    /// The slot name.
    static let slot = "slot"

    /// The reasoning effort level.
    static let effort = "effort"

    /// The sum of the fed tokens of each call.
    static let inputTokens = "inputTokens"

    /// The sum of the cached tokens of each call.
    static let cachedTokens = "cachedTokens"

    /// The sum of the generated tokens of each call.
    static let outputTokens = "outputTokens"

    /// The time to the first token of the first call that has one.
    static let firstTokenMs = "firstTokenMs"

    /// The sum of the decode time of each call.
    static let decodeMs = "decodeMs"

    /// The wall time of the turn.
    static let durationMs = "durationMs"
  }

  /// The sum of the fed tokens of each call, or `nil` before the first call
  /// report.
  private(set) var inputTokens: Int?

  /// The sum of the cached tokens of each call that reported a cache count,
  /// or `nil` when no call reported one.
  private(set) var cachedTokens: Int?

  /// The sum of the generated tokens of each call, or `nil` before the first
  /// call report.
  private(set) var outputTokens: Int?

  /// The time to the first token of the first call that has one, or `nil`
  /// when no call has one. A buffered call has no such time.
  private(set) var firstTokenTime: Duration?

  /// The sum of the decode time of each call that has one, or `nil` when no
  /// call has one.
  private(set) var decodeTime: Duration?

  /// Adds the usage report of one generation call to the sums.
  ///
  /// - Parameter call: The usage report of the call.
  mutating func record(_ call: GenerationCallUsage) {
    inputTokens = (inputTokens ?? 0) + call.tokensIn
    outputTokens = (outputTokens ?? 0) + call.tokensOut
    if let cached = call.tokensCached {
      cachedTokens = (cachedTokens ?? 0) + cached
    }
    if firstTokenTime == nil {
      firstTokenTime = call.timeToFirstToken
    }
    if let decode = call.decodeTime {
      decodeTime = (decodeTime ?? .zero) + decode
    }
  }

  /// The `_meta` object of the end of the turn: ``metaKey`` and the
  /// generation facts of the turn.
  ///
  /// - Parameters:
  ///   - model: The model facts of the turn.
  ///   - duration: The wall time of the turn, from the open of the prompt to
  ///     its end, or `nil` when it is not known.
  /// - Returns: The object. A fact that is not known has no field.
  func meta(of model: TurnModel, duration: Duration?) -> FoundationModelsACP.JSONValue {
    let texts: [(String, String?)] = [
      (Field.model, model.model), (Field.slot, model.slot), (Field.effort, model.effort),
    ]
    let numbers: [(String, Int?)] = [
      (Field.inputTokens, inputTokens), (Field.cachedTokens, cachedTokens),
      (Field.outputTokens, outputTokens),
      (Field.firstTokenMs, firstTokenTime.map(Self.milliseconds(of:))),
      (Field.decodeMs, decodeTime.map(Self.milliseconds(of:))),
      (Field.durationMs, duration.map(Self.milliseconds(of:))),
    ]
    let textFields = texts.compactMap { name, text in
      text.map { (name, FoundationModelsACP.JSONValue.string($0)) }
    }
    let numberFields = numbers.compactMap { name, number in
      number.map { (name, FoundationModelsACP.JSONValue.number(Double($0))) }
    }
    let facts = Dictionary(uniqueKeysWithValues: textFields + numberFields)
    return .object([Self.metaKey: .object(facts)])
  }

  /// The whole milliseconds of `duration`, rounded to the nearest one.
  ///
  /// - Parameter duration: The time.
  /// - Returns: The milliseconds.
  private static func milliseconds(of duration: Duration) -> Int {
    let (seconds, attoseconds) = duration.components
    let milliseconds =
      Double(seconds) * millisecondsPerSecond + Double(attoseconds) / attosecondsPerMillisecond
    return Int(milliseconds.rounded())
  }
}

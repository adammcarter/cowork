import Foundation

/// The usage counts a transport reported for one endpoint response.
///
/// `reported` means at least one accepted count was read. `not_reported` means
/// none was; it never means zero and never means an estimate. A missing count
/// is said out loud by omitting its line — never filled in from the others,
/// never guessed, never written as zero.
public struct EndpointUsage: Sendable, Equatable {
  /// Where the observation came from, and — when nothing was read — why.
  ///
  /// Closed on purpose: each word is a different fact a caller acts on.
  /// `usageAbsent` is not the word for an unrecognised spelling, and
  /// `usageUnrecognized` is not the word for a body cowork refused to judge.
  public enum Source: String, Sendable, Equatable {
    /// A `usage` object was present and at least one accepted count was read.
    case usageObject = "endpoint.usage_object"
    /// A `usage` member was present and no accepted count could be read.
    case usageUnrecognized = "endpoint.usage_unrecognized"
    /// The completion was valid for the dialect and carried no `usage` member.
    case usageAbsent = "endpoint.usage_absent"
    /// Refused, cut short, faulted, or no response. Usage MAY have existed in
    /// a body cowork refused to judge; nothing is scavenged from one.
    case responseNotJudged = "endpoint.response_not_judged"
  }

  public let source: Source
  public let promptTokens: Int?
  public let completionTokens: Int?
  public let totalTokens: Int?

  public init(
    source: Source,
    promptTokens: Int? = nil,
    completionTokens: Int? = nil,
    totalTokens: Int? = nil,
  ) {
    self.source = source
    self.promptTokens = promptTokens
    self.completionTokens = completionTokens
    self.totalTokens = totalTokens
  }

  /// At least one accepted count was read. The counts are the fact, whichever
  /// source word a caller constructed this with.
  public var isReported: Bool {
    promptTokens != nil || completionTokens != nil || totalTokens != nil
  }

  /// The measurement lines this observation puts on the record, in the order a
  /// caller reads them. A count line appears only for a member actually read.
  public var notes: [String] {
    var lines = [
      "endpoint.usage=" + (isReported ? "reported" : "not_reported"),
      "endpoint.usage_source=" + source.rawValue,
    ]
    if let promptTokens {
      lines.append("endpoint.usage_prompt_tokens=\(promptTokens)")
    }
    if let completionTokens {
      lines.append("endpoint.usage_completion_tokens=\(completionTokens)")
    }
    if let totalTokens {
      lines.append("endpoint.usage_total_tokens=\(totalTokens)")
    }
    return lines
  }

  /// Usage taken from a body that has ALREADY passed the dialect gate — one
  /// parse, at the validation site, and nowhere else. Cost and currency
  /// members are never read; another dialect's aliases are never read.
  static func read(_ object: [String: Any]) -> EndpointUsage {
    guard let member = object["usage"], !(member is NSNull) else {
      return EndpointUsage(source: .usageAbsent)
    }
    guard let usage = member as? [String: Any] else {
      // Present but not an object: something was said in a shape this build
      // will not interpret as counts.
      return EndpointUsage(source: .usageUnrecognized)
    }
    // ONLY these three spellings. `input_tokens` / `output_tokens` are another
    // dialect's aliases, and picking between two members that could disagree
    // is cowork choosing which number to believe.
    let prompt = count(usage["prompt_tokens"])
    let completion = count(usage["completion_tokens"])
    let total = count(usage["total_tokens"])
    guard prompt != nil || completion != nil || total != nil else {
      return EndpointUsage(source: .usageUnrecognized)
    }
    return EndpointUsage(
      source: .usageObject,
      promptTokens: prompt,
      completionTokens: completion,
      totalTokens: total,
    )
  }

  /// A count is read only when it is a JSON number that is a non-negative
  /// integer. String, null, negative, fractional and boolean members are
  /// simply not read; the members beside them are unaffected.
  private static func count(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber else { return nil }
    // JSONSerialization boxes booleans as NSNumber; a true is not a count.
    guard CFGetTypeID(number as CFTypeRef) != CFBooleanGetTypeID() else { return nil }
    switch String(cString: number.objCType) {
    case "c", "s", "i", "l", "q":
      let integer = number.int64Value
      guard integer >= 0 else { return nil }
      return Int(exactly: integer)
    case "C", "S", "I", "L", "Q":
      return Int(exactly: number.uint64Value)
    case "f", "d":
      let floating = number.doubleValue
      guard floating.isFinite, floating >= 0 else { return nil }
      // `exactly` admits `1e3` and `12.0` and refuses a fractional or
      // out-of-range value without rounding it or trapping on conversion.
      return Int(exactly: floating)
    default:
      return nil
    }
  }
}

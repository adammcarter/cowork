import Foundation

/// The usage counts a transport reported for one dispatch.
///
/// `reported` means at least one accepted count was read. `not_reported` means
/// none was read; it never means zero or an estimate. A missing count is said
/// out loud by omitting its line — never filled in from the others, never
/// guessed from character counts, never written as zero.
public struct UsageEvidence: Equatable, Sendable {
    /// Where the observation came from, and — when nothing was read — why.
    ///
    /// Closed on purpose: each word is a different fact a caller acts on.
    /// `usage_absent` is not the word for an unrecognised spelling, and
    /// `usage_unrecognized` is not the word for a body cowork refused to judge.
    public enum Source: String, Equatable, Sendable {
        /// A `usage` object was present and at least one accepted count was read.
        case endpointUsageObject = "endpoint.usage_object"
        /// A `usage` object was present and no accepted count could be read.
        case endpointUsageUnrecognized = "endpoint.usage_unrecognized"
        /// The completion was valid for the dialect and carried no `usage` member.
        case endpointUsageAbsent = "endpoint.usage_absent"
        /// Refused, cut short, faulted, or no response — nothing cowork would
        /// read from. Usage MAY have existed in a body cowork refused to judge;
        /// the refused body is retained on stderr, so no evidence is scavenged.
        case endpointResponseNotJudged = "endpoint.response_not_judged"
        /// Cowork has no mechanism to read usage from a CLI transport. Not a
        /// declaration a user can flip; the channel is unsupported.
        case cliUsageNotSupported = "cli.usage_not_supported"
    }

    public let source: Source
    public let promptTokens: Int?
    public let completionTokens: Int?
    public let totalTokens: Int?

    public init(source: Source, promptTokens: Int? = nil,
                completionTokens: Int? = nil, totalTokens: Int? = nil) {
        self.source = source
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = totalTokens
    }

    /// At least one accepted count was read. Independent of which source word
    /// a caller constructed; the counts are the fact.
    public var isReported: Bool {
        promptTokens != nil || completionTokens != nil || totalTokens != nil
    }

    /// The status lines for this observation, in the order a caller reads them.
    ///
    /// Count lines appear only for members that were actually read — never
    /// zeros, never blanks, never a total invented from prompt and completion.
    var renderedEntries: [Answer.Entry] {
        var lines: [Answer.Entry] = [
            .field("usage", .exact(isReported ? "reported" : "not_reported")),
            .field("usage-source", .exact(source.rawValue)),
        ]
        if let promptTokens {
            lines.append(.field("usage-prompt-tokens", .count(promptTokens)))
        }
        if let completionTokens {
            lines.append(.field("usage-completion-tokens", .count(completionTokens)))
        }
        if let totalTokens {
            lines.append(.field("usage-total-tokens", .count(totalTokens)))
        }
        return lines
    }

    /// The same lines, for anything that still wants text. Derived from the
    /// entries so the two cannot come apart.
    var renderedLines: [String] { Answer(renderedEntries).text.split(separator: "\n").map(String.init) }

    /// What a schema declares about these five keys — read off the widest
    /// possible observation rather than written out again.
    static var schemaProperties: [AnswerSchema.Property] {
        [.init("usage", .string), .init("usage-source", .string),
         .init("usage-prompt-tokens", .number),
         .init("usage-completion-tokens", .number),
         .init("usage-total-tokens", .number)]
    }

    /// Usage evidence taken from a completion object that already passed
    /// dialect validation — one parse, at the validation site, and nowhere
    /// else. Cost and currency members are never read; aliases are never read.
    static func fromValidatedCompletion(_ object: [String: Any]) -> UsageEvidence {
        guard present(object["usage"]) else {
            return UsageEvidence(source: .endpointUsageAbsent)
        }
        guard let usage = object["usage"] as? [String: Any] else {
            // Present but not an object: something was said in a shape this
            // build will not interpret as counts.
            return UsageEvidence(source: .endpointUsageUnrecognized)
        }
        // ONLY these three spellings. `input_tokens` / `output_tokens` are
        // another dialect's aliases; picking between two members that could
        // disagree is cowork choosing which number to believe.
        let prompt = nonNegativeInteger(usage["prompt_tokens"])
        let completion = nonNegativeInteger(usage["completion_tokens"])
        let total = nonNegativeInteger(usage["total_tokens"])
        guard prompt != nil || completion != nil || total != nil else {
            return UsageEvidence(source: .endpointUsageUnrecognized)
        }
        return UsageEvidence(source: .endpointUsageObject,
                             promptTokens: prompt,
                             completionTokens: completion,
                             totalTokens: total)
    }

    /// A JSON member is there at all. `NSNull` is the document saying the
    /// field is absent, matching the rule `EndpointRelay` already keeps.
    private static func present(_ member: Any?) -> Bool {
        guard let member else { return false }
        return !(member is NSNull)
    }

    /// A count is read only when it is a JSON number that is a non-negative
    /// integer. String, null, negative, fractional, boolean — that member is
    /// simply not read; the others are unaffected.
    private static func nonNegativeInteger(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber else { return nil }
        // JSONSerialization boxes booleans as NSNumber; a true is not a count.
        if CFGetTypeID(number as CFTypeRef) == CFBooleanGetTypeID() { return nil }

        switch String(cString: number.objCType) {
        case "c", "s", "i", "l", "q":
            let integer = number.int64Value
            guard integer >= 0 else { return nil }
            return Int(exactly: integer)
        case "C", "S", "I", "L", "Q":
            return Int(exactly: number.uint64Value)
        case "f", "d":
            let floatingPoint = number.doubleValue
            guard floatingPoint.isFinite, floatingPoint >= 0 else { return nil }
            // `exactly` admits `1e3` and `12.0`, but rejects a fractional or
            // out-of-range value without rounding it or trapping on conversion.
            return Int(exactly: floatingPoint)
        default:
            return nil
        }
    }
}

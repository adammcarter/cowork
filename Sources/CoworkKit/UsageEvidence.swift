/// The usage counts a transport reported for one dispatch.
///
/// `reported` means at least one accepted count was read. `not_reported` means
/// none was read; it never means zero or an estimate.
public struct UsageEvidence: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable {
        case endpointUsageObject = "endpoint.usage_object"
        case endpointUsageUnrecognized = "endpoint.usage_unrecognized"
        case endpointUsageAbsent = "endpoint.usage_absent"
        case endpointResponseNotJudged = "endpoint.response_not_judged"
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
}

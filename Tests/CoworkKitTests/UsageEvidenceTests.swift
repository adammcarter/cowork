@testable import CoworkKit
import Testing

/// The vocabulary and rendering of evidence a transport actually reported.
@Suite
struct UsageEvidenceTests {
    private func status(_ usage: UsageEvidence?) -> DispatchStatus {
        DispatchStatus(id: DispatchID(), backend: "endpoint/model", task: "work",
                       workspace: nil, state: .succeeded, verdict: nil,
                       containment: .unchecked, outputSettlement: .complete,
                       output: nil, session: nil, standing: nil, continuation: nil,
                       usage: usage)
    }

    @Test func `renders every count an endpoint reported`() {
        let rendered = status(UsageEvidence(source: .endpointUsageObject,
                                            promptTokens: 11, completionTokens: 1,
                                            totalTokens: 12)).rendered

        #expect(rendered.contains("""
        usage: reported
        usage-source: endpoint.usage_object
        usage-prompt-tokens: 11
        usage-completion-tokens: 1
        usage-total-tokens: 12
        """))
    }

    @Test func `renders only the partial count the endpoint reported`() {
        let rendered = status(UsageEvidence(source: .endpointUsageObject,
                                            promptTokens: 11)).rendered

        #expect(rendered.contains("usage: reported\nusage-source: endpoint.usage_object\nusage-prompt-tokens: 11")
            && !rendered.contains("usage-completion-tokens:")
            && !rendered.contains("usage-total-tokens:"))
    }

    @Test func `renders an unrecognised usage object as not reported`() {
        let rendered = status(UsageEvidence(source: .endpointUsageUnrecognized)).rendered

        #expect(rendered.contains("usage: not_reported\nusage-source: endpoint.usage_unrecognized")
            && !rendered.contains("usage-prompt-tokens:")
            && !rendered.contains("usage-completion-tokens:")
            && !rendered.contains("usage-total-tokens:"))
    }

    @Test func `renders a validated completion with no usage member as not reported`() {
        let rendered = status(UsageEvidence(source: .endpointUsageAbsent)).rendered

        #expect(rendered.contains("usage: not_reported\nusage-source: endpoint.usage_absent")
            && !rendered.contains("usage-prompt-tokens:"))
    }

    @Test func `renders a refused response as not judged rather than scavenged`() {
        let rendered = status(UsageEvidence(source: .endpointResponseNotJudged)).rendered

        #expect(rendered.contains("usage: not_reported\nusage-source: endpoint.response_not_judged")
            && !rendered.contains("usage-total-tokens:"))
    }

    @Test func `renders CLI usage as unsupported rather than inspecting stdout`() {
        let rendered = status(UsageEvidence(source: .cliUsageNotSupported)).rendered

        #expect(rendered.contains("usage: not_reported\nusage-source: cli.usage_not_supported")
            && !rendered.contains("usage-prompt-tokens:"))
    }

    @Test func `does not invent a total from prompt and completion`() {
        let rendered = status(UsageEvidence(source: .endpointUsageObject,
                                            promptTokens: 11, completionTokens: 1)).rendered

        #expect(rendered.contains("usage-prompt-tokens: 11")
            && rendered.contains("usage-completion-tokens: 1")
            && !rendered.contains("usage-total-tokens:"))
    }

    @Test func `does not invent prompt or completion from a reported total`() {
        let rendered = status(UsageEvidence(source: .endpointUsageObject,
                                            totalTokens: 12)).rendered

        #expect(rendered.contains("usage-total-tokens: 12")
            && !rendered.contains("usage-prompt-tokens:")
            && !rendered.contains("usage-completion-tokens:"))
    }
}

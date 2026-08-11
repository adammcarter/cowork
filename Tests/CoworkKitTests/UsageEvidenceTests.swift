@testable import CoworkKit
import Foundation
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

    @Test func `parser preserves prompt and completion without creating a total`() throws {
        let completion = try #require(JSONSerialization.jsonObject(with: Data("""
        {"usage":{"prompt_tokens":11,"completion_tokens":1}}
        """.utf8)) as? [String: Any])

        let evidence = UsageEvidence.fromValidatedCompletion(completion)

        #expect(evidence.source == .endpointUsageObject
            && evidence.promptTokens == 11
            && evidence.completionTokens == 1
            && evidence.totalTokens == nil)
    }

    @Test func `parser preserves a total without creating prompt or completion`() throws {
        let completion = try #require(JSONSerialization.jsonObject(with: Data("""
        {"usage":{"total_tokens":12}}
        """.utf8)) as? [String: Any])

        let evidence = UsageEvidence.fromValidatedCompletion(completion)

        #expect(evidence.source == .endpointUsageObject
            && evidence.promptTokens == nil
            && evidence.completionTokens == nil
            && evidence.totalTokens == 12)
    }

    @Test func `preserves an exactly reported integer beyond Double precision`() throws {
        let completion = try #require(JSONSerialization.jsonObject(with: Data("""
        {"usage":{"prompt_tokens":9007199254740993}}
        """.utf8)) as? [String: Any])

        let rendered = status(UsageEvidence.fromValidatedCompletion(completion)).rendered

        #expect(rendered.contains("usage-prompt-tokens: 9007199254740993"))
    }

    @Test func `does not crash or report a provider integer beyond Int`() throws {
        let completion = try #require(JSONSerialization.jsonObject(with: Data("""
        {"usage":{"prompt_tokens":9223372036854775808}}
        """.utf8)) as? [String: Any])

        let rendered = status(UsageEvidence.fromValidatedCompletion(completion)).rendered

        #expect(rendered.contains("usage: not_reported\nusage-source: endpoint.usage_unrecognized")
            && !rendered.contains("usage-prompt-tokens:"))
    }

    @Test func `refuses persisted usage counts without compatible source evidence`() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("usage-evidence-damage-\(UUID().uuidString)")
        let store = try FileSystemDispatchRecords(root: root)
        defer { try? FileManager.default.removeItem(at: root) }

        for source in ["endpoint.usage_absent", "unknown.usage_source", nil] {
            let id = DispatchID()
            try store.write(DispatchRecord(id: id, backend: "endpoint/model", task: "work",
                                           workspace: nil).carrying(
                usage: UsageEvidence(source: .endpointUsageAbsent)))
            let file = root.appendingPathComponent(id.value).appendingPathComponent("record.json")
            var stored = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file))
                as? [String: Any])
            stored["usagePromptTokens"] = 41
            if let source {
                stored["usageSource"] = source
            } else {
                stored.removeValue(forKey: "usageSource")
            }
            try JSONSerialization.data(withJSONObject: stored).write(to: file)

            #expect(throws: DispatchRecordFault.self) {
                try store.record(id)
            }
        }
    }
}

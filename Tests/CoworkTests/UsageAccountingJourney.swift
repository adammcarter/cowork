//: @use-case:dispatch.endpoint.usage_is_reported_only_when_the_validated_transport_said_so
import Foundation
import Testing

/// The wire is the authority for endpoint usage; no other text is a usage channel.
@Suite
struct UsageAccountingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func completion(usage: String? = nil, finishing: String = "stop") -> String {
        let usageMember = usage.map { ",\"usage\":\($0)" } ?? ""
        return httpResponse(200, "OK", body: """
        {"id":"usage-red","choices":[{"message":{"role":"assistant","content":"counted reply"},\
        "finish_reason":"\(finishing)"}]\(usageMember)}
        """)
    }

    private func endpointStatus(response: String, named name: String) throws -> String {
        let endpoint = try StubEndpoint(stage, named: name, replying: response)
        try endpoint.start()
        defer { endpoint.stop() }

        let ending = try endpointEnding(task: "report usage", backend: "omlx/model",
                                         in: try stage.endpointConfigured(port: endpoint.port))
        #expect(!ending.dispatchWasRefused, "the local endpoint was admitted: \(ending.status)")
        #expect(endpoint.request.count == 1, "\(endpoint.request.summary)")
        return ending.status
    }

    @Test func `a validated endpoint completion reports all three counts`() throws {
        let status = try endpointStatus(
            response: completion(usage: #"{"prompt_tokens":11,"completion_tokens":1,"total_tokens":12}"#),
            named: "all-counts")

        #expect(status.contains("""
        usage: reported
        usage-source: endpoint.usage_object
        usage-prompt-tokens: 11
        usage-completion-tokens: 1
        usage-total-tokens: 12
        """))
    }

    @Test func `a validated endpoint completion reports only its prompt count`() throws {
        let status = try endpointStatus(response: completion(usage: #"{"prompt_tokens":11}"#),
                                        named: "prompt-only")

        #expect(status.contains("usage: reported\nusage-source: endpoint.usage_object\nusage-prompt-tokens: 11")
            && !status.contains("usage-completion-tokens:")
            && !status.contains("usage-total-tokens:"))
    }

    @Test func `a validated endpoint completion does not total prompt and completion counts`() throws {
        let status = try endpointStatus(
            response: completion(usage: #"{"prompt_tokens":11,"completion_tokens":1}"#),
            named: "prompt-and-completion")

        #expect(status.contains("usage-prompt-tokens: 11")
            && status.contains("usage-completion-tokens: 1")
            && !status.contains("usage-total-tokens:"))
    }

    @Test func `a validated endpoint completion does not split a reported total`() throws {
        let status = try endpointStatus(response: completion(usage: #"{"total_tokens":12}"#),
                                        named: "total-only")

        #expect(status.contains("usage-total-tokens: 12")
            && !status.contains("usage-prompt-tokens:")
            && !status.contains("usage-completion-tokens:"))
    }

    @Test func `aliases alone are said to be an unrecognised usage object`() throws {
        let status = try endpointStatus(
            response: completion(usage: #"{"input_tokens":11,"output_tokens":1}"#),
            named: "aliases")

        #expect(status.contains("usage: not_reported\nusage-source: endpoint.usage_unrecognized")
            && !status.contains("usage-prompt-tokens:"))
    }

    @Test func `an empty usage object is said to be unrecognised`() throws {
        let status = try endpointStatus(response: completion(usage: "{}"), named: "empty")

        #expect(status.contains("usage: not_reported\nusage-source: endpoint.usage_unrecognized")
            && !status.contains("usage-total-tokens:"))
    }

    @Test func `a validated completion without usage says usage was absent`() throws {
        let status = try endpointStatus(response: completion(), named: "absent")

        #expect(status.contains("usage: not_reported\nusage-source: endpoint.usage_absent")
            && !status.contains("usage-prompt-tokens:"))
    }

    @Test func `invalid count members are ignored independently`() throws {
        let cases = [
            #"{"prompt_tokens":"11","completion_tokens":1}"#,
            #"{"prompt_tokens":null,"completion_tokens":1}"#,
            #"{"prompt_tokens":-1,"completion_tokens":1}"#,
            #"{"prompt_tokens":1.5,"completion_tokens":1}"#,
        ]

        let statuses = try cases.enumerated().map { index, usage in
            try endpointStatus(response: completion(usage: usage), named: "invalid-\(index)")
        }
        #expect(statuses.allSatisfy {
            $0.contains("usage: reported")
                && $0.contains("usage-completion-tokens: 1")
                && !$0.contains("usage-prompt-tokens:")
        }, "\(statuses)")
    }

    @Test func `a count of zero is reported rather than discarded as invalid`() throws {
        // Zero is a NUMBER the transport stated, not a missing member: the
        // endpoint said this completion read no prompt tokens. The list above
        // walks a string, a null, a negative and a fraction — every one of them
        // away from the boundary — so a build that dropped counts at `> 0`
        // instead of `>= 0` passes all four while silently reporting "no prompt
        // count" for a completion that carried one.
        let status = try endpointStatus(
            response: completion(usage: #"{"prompt_tokens":0,"completion_tokens":1,"total_tokens":1}"#),
            named: "zero-prompt")

        #expect(status.contains("usage: reported\nusage-source: endpoint.usage_object"),
                "\(status)")
        #expect(status.contains("usage-prompt-tokens: 0"), """
        a zero the endpoint reported came back as no count at all, which is the same answer \
        a completion that said nothing about prompt tokens gets: \(status)
        """)
        // The neighbours, so the assertion above is about the zero rather than
        // about a build that lost the whole usage object.
        #expect(status.contains("usage-completion-tokens: 1")
            && status.contains("usage-total-tokens: 1"), "\(status)")
    }

    @Test func `a length ending remains failed while its reported counts survive`() throws {
        let status = try endpointStatus(
            response: completion(usage: #"{"total_tokens":12}"#, finishing: "length"),
            named: "length")

        #expect(status.contains("state: failed")
            && status.contains("usage: reported")
            && status.contains("usage-total-tokens: 12"))
    }

    @Test func `a refused provider body is not scavenged for usage`() throws {
        let body = #"{"error":{"message":"quota"},"usage":{"prompt_tokens":11}}"#
        let status = try endpointStatus(response: httpResponse(500, "Server Error", body: body),
                                        named: "refused")

        #expect(status.contains("state: failed")
            && status.contains("usage: not_reported\nusage-source: endpoint.response_not_judged")
            && status.contains("quota")
            && !status.contains("usage-prompt-tokens:"))
    }

    @Test func `a cut response is not scavenged for usage`() throws {
        let response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
            + "Content-Length: 400\r\nConnection: close\r\n\r\n"
            + #"{"choices":[{"message":{"role":"assistant","content":"cut"},"finish_reason":"stop"}],"usage":{"prompt_tokens":11"#
        let status = try endpointStatus(response: response, named: "cut")

        #expect(status.contains("usage: not_reported\nusage-source: endpoint.response_not_judged")
            && !status.contains("usage-prompt-tokens:"))
    }

    @Test func `a CLI worker's usage-shaped stdout is not a usage channel`() throws {
        let worker = try stage.script("usage-shaped-cli", """
        printf '%s' '{"usage":{"input_tokens":11,"output_tokens":1,"total_tokens":12}}'
        """)
        let status = try endpointEnding(task: "report usage", backend: "local",
                                        in: try stage.configured(stage.backend("local", running: worker)))
            .status

        #expect(spokenOnStdout(status).contains("input_tokens")
            && status.contains("usage: not_reported\nusage-source: cli.usage_not_supported")
            && !status.contains("usage-total-tokens:"))
    }
}
//: @use-case:end dispatch.endpoint.usage_is_reported_only_when_the_validated_transport_said_so

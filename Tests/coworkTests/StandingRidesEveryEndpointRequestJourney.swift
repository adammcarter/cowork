//: @use-case:dispatch.standing.an_endpoint_dispatch_carries_the_prose_in_the_request_and_needs_no_file
import Foundation
import Testing

/// The journey for
/// `dispatch.standing.an_endpoint_dispatch_carries_the_prose_in_the_request_and_needs_no_file`.
///
/// The endpoint carrier has no config knob and needs none: cowork owns the
/// message list, so the prose rides on the request its dialect encodes. There
/// is nothing to write, nothing to claim, nothing to clean up and no carrier to
/// leave behind — every hazard round 1 found belongs to the CLI transport
/// alone.
///
/// It is also a DIFFERENT claim from the CLI's rather than a stronger one:
/// `endpoint.standing-in-request` is about the request cowork SENT. It says
/// nothing about the model, which is exactly the line the CLI's
/// `standing.load=unverified` draws in the other direction.
///
/// **What this build can and cannot show about "every request".** A dispatch to
/// a model is ONE bounded request in this build — there are no turns and no
/// continuations — so "every" is measured as every request the station sends
/// across two dispatches, not across a conversation. The multi-turn form of the
/// claim has nothing to attach to yet, and pretending otherwise would be a
/// journey asserting about a shape that does not exist.
@Suite
struct StandingRidesEveryEndpointRequestJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func configured(port: Int) throws -> [String: String] {
        try stage.configured("""
        [cli.local]
        executable = "/bin/sh"
        args = ["-c", "printf 'a local worker ran'", "{task}"]
        task_delivery = "argv"

        [provider.omlx]
        base_url = "http://127.0.0.1:\(port)"

        """)
    }

    @Test func `puts the prose in the request it actually sent`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")
        let stub = try StubEndpoint(stage, named: "carries",
                                    replying: completionResponse(saying: "understood"))
        try stub.start()
        defer { stub.stop() }

        let outcome = try standingDispatch("what are the rules", to: "omlx/qwen",
                                           prose: conspicuousProse,
                                           in: try configured(port: stub.port))

        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        let request = stub.request
        #expect(request.count == 1, "nothing reached the endpoint: \(stub.trouble)")

        let body = try #require(request.json, "the body was not JSON: \(request.summary)")
        let messages = try #require(body["messages"] as? [[String: Any]],
                                    "no message list at all: \(request.summary)")
        let system = messages.first { $0["role"] as? String == "system" }
        let carried = try #require(system?["content"] as? String, """
            the request carries no system message, so the caller's standing rules were dropped \
            on the way to a host that would have honoured them: \(request.summary)
            """)
        #expect(carried == conspicuousProse, """
            the prose on the wire is not the prose the caller handed cowork — no truncation, \
            no reformatting, no re-encoding: \(carried)
            """)
        #expect(messages.contains { $0["role"] as? String == "user" }, """
            and the task itself is still there beside it: \(request.summary)
            """)

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }

    @Test func `carries it on every request the station sends, not just the first`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")
        let stub = try StubEndpoint(stage, named: "twice",
                                    replying: completionResponse(saying: "understood"),
                                    servingUpTo: 2)
        try stub.start()
        defer { stub.stop() }
        let environment = try configured(port: stub.port)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch", ["task": "first", "backend": "omlx/qwen",
                                             "workspace": NSNull(),
                                             "standing": conspicuousProse]) },
            { replies in .call(id: 3, "wait", ["id": replies[2]?.text ?? "",
                                               "timeout_seconds": 25]) },
            { _ in .call(id: 4, "dispatch", ["task": "second", "backend": "omlx/qwen",
                                             "workspace": NSNull(),
                                             "standing": conspicuousProse]) },
            { replies in .call(id: 5, "wait", ["id": replies[4]?.text ?? "",
                                               "timeout_seconds": 25]) },
        ], environment: environment)

        #expect(replies[2]?.isError == false, "\(replies[2]?.text ?? "no reply")")
        #expect(replies[4]?.isError == false, "\(replies[4]?.text ?? "no reply")")

        let received = stub.received
        #expect(SentRequest(received).count == 2,
                "both dispatches must have reached the endpoint: \(stub.trouble)")
        let carried = received.components(separatedBy: standingSentinel).count - 1
        #expect(carried == 2, """
            the prose rode \(carried) of the 2 requests this station sent. Standing prose the \
            worker sees only on the first turn is exactly what this argument exists not to be.
            """)

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }

    @Test func `writes no carrier for it, and says which claim it is making`() throws {
        #expect(nothingWasInterpreted, "the canary was already there before this test ran")
        let stub = try StubEndpoint(stage, named: "nofile",
                                    replying: completionResponse(saying: "understood"))
        try stub.start()
        defer { stub.stop() }

        let outcome = try standingDispatch("what are the rules", to: "omlx/qwen",
                                           prose: conspicuousProse,
                                           in: try configured(port: stub.port))

        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        #expect(outcome.status.contains("endpoint.standing-in-request"), """
            the record does not say what this dispatch's standing claim is worth. It is a fact \
            about the request cowork sent, and a different one from the CLI carrier's: \
            \(outcome.status)
            """)
        #expect(!outcome.status.contains("standing.written"), """
            an endpoint dispatch wrote a carrier file. There is nothing to point at a file \
            with, so a file is prose left on disk for nobody: \(outcome.status)
            """)
        #expect(!outcome.status.contains("standing.load=unverified"), """
            that is the CLI carrier's word, and it is not this one's: cowork knows exactly what \
            it put in the request it sent: \(outcome.status)
            """)

        let rows = try capabilityRowsRaw(from: try configured(port: stub.port))
        let row = try #require(rows["omlx"], "\(rows)")
        #expect(row.contains("standing: true"), "\(row)")
        #expect(row.contains("endpoint.standing-in-request"), """
            the endpoint row borrows the CLI's word or says nothing, and they are different \
            claims: \(row)
            """)

        #expect(nothingWasInterpreted,
                "a payload naming \(standingCanary) was interpreted rather than carried")
    }
}
//: @use-case:end dispatch.standing.an_endpoint_dispatch_carries_the_prose_in_the_request_and_needs_no_file

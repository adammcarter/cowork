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
///
/// **And "every" is asked of each request separately.** Counting sentinels
/// across the whole log answers a different question: two requests and two
/// sightings is satisfied perfectly by prose that rode the first request twice
/// and missed the second — the exact build this claim exists to catch. The log
/// is split on its request lines and each chunk is asked on its own.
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
        kind = "openai_compatible"

        """)
    }

    @Test func `puts the prose in the request it actually sent`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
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

        // ORDER, which nothing above can see. The lookup that found the system
        // message is keyed on the role and is indifferent to where it sits, and
        // `contains` says only that a user turn exists somewhere. The rule the
        // builder's own comment states is that the prose goes in FIRST — rules
        // for the exchange precede the turn they govern, which is what the
        // dialect's system slot means. Sent the other way round, against a host
        // that honours only a leading system message, the caller's standing
        // instructions are ignored while the record still says
        // `endpoint.standing-in-request`.
        //
        // Presence and count as well as position: a build that sent the two in
        // the right order and also smuggled a third message past the caller
        // would satisfy every index assertion on its own.
        #expect(messages.count == 2, """
            this dispatch handed cowork one piece of standing prose and one task, so the request \
            carries exactly two messages. \(messages.count) went out: \
            \(messages.map { $0["role"] as? String ?? "<no role>" })
            """)
        #expect(messages.first?["role"] as? String == "system", """
            the rules do not lead the request. The first message is \
            `\(messages.first?["role"] as? String ?? "<no role>")`, so a provider that honours \
            only a leading system message was sent the task before the rules governing it: \
            \(request.summary)
            """)
        #expect(messages.last?["role"] as? String == "user", """
            the task is not the turn being governed: \(request.summary)
            """)
        #expect(messages.last?["content"] as? String == "what are the rules", """
            and the user turn is the caller's task verbatim: \(request.summary)
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `carries it on every request the station sends, not just the first`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        let stub = try StubEndpoint(stage, named: "twice",
                                    replying: completionResponse(saying: "understood"),
                                    servingUpTo: 2)
        try stub.start()
        defer { stub.stop() }
        let environment = try configured(port: stub.port)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "first", "backend": "omlx/qwen",
                                             "workspace": NSNull(),
                                             "standing": conspicuousProse]) },
            { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                               "timeout_seconds": 25]) },
            { _ in .call(id: 4, "dispatch_start", ["intent": "a journey dispatch", "task": "second", "backend": "omlx/qwen",
                                             "workspace": NSNull(),
                                             "standing": conspicuousProse]) },
            { replies in .call(id: 5, "dispatch_wait", ["id": identifier(replies[4]),
                                               "timeout_seconds": 25]) },
        ], environment: environment)

        #expect(replies[2]?.isError == false, "\(replies[2]?.text ?? "no reply")")
        #expect(replies[4]?.isError == false, "\(replies[4]?.text ?? "no reply")")

        // ASKED OF EACH REQUEST SEPARATELY. A count of sentinels over the whole
        // log is satisfied perfectly by a build that put the prose in the first
        // request twice and left it out of the second — which is exactly the
        // build "not just the first" exists to catch, passing on arithmetic.
        let sent = requestsSeparately(stub.received)
        #expect(sent.count == 2,
                "both dispatches must have reached the endpoint: \(stub.trouble)")
        for (index, request) in sent.enumerated() {
            #expect(request.contains(standingSentinel), """
                request \(index + 1) of the \(sent.count) this station sent carries no standing \
                prose. Prose a worker sees only on the first turn is exactly what this argument \
                exists not to be: \(request.prefix(400))
                """)
        }

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `writes no carrier for it, and says which claim it is making`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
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

        // AND THE SAME CLAIM MEASURED ON DISK. The line above is about what the
        // RECORD says; a build that wrote a carrier and recorded nothing about
        // it satisfies that completely, and leaves the caller's prose sitting in
        // the records root for a worker that will never look. Only the
        // filesystem settles this one.
        //
        // A CARRIER is a file whose bytes ARE the prose — that is what makes it
        // readable by a worker pointed at it. RETAINED bytes are a different
        // thing and are required elsewhere (ADR 025 clause 10): the record holds
        // the prose inside its own structure, so an equality test tells the two
        // apart where a substring search would refuse the retention this design
        // asks for.
        let carriedProse = Data(conspicuousProse.utf8)
        let kept = everyFileUnder(stage.records(of: outcome.id))
        #expect(!kept.isEmpty, """
            nothing at all is under `\(stage.records(of: outcome.id).path)`, so no file was \
            examined and the absence asserted below is vacuous
            """)
        let carriers = kept.filter { $0.value == carriedProse }
        #expect(carriers.isEmpty, """
            \(carriers.count) file(s) under this dispatch's own records hold the caller's prose \
            and nothing else — that is a carrier, whatever the record does or does not say \
            about writing one: \(carriers.keys.sorted())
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

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }
}
//: @use-case:end dispatch.standing.an_endpoint_dispatch_carries_the_prose_in_the_request_and_needs_no_file

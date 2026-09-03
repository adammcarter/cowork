//: @use-case:dispatch.endpoint.cowork_stopping_its_wait_is_never_the_provider_stopping
import Foundation
import Testing

/// The journey for
/// `dispatch.endpoint.cowork_stopping_its_wait_is_never_the_provider_stopping`.
///
/// Named at the end of three adversarial rounds as **the one place this design
/// is most likely to survive review and still be got wrong in code**:
///
/// ```
///   claiming the ending and closing the evidence path are TWO things.
///   a cancellation may win once — and must not, in winning, slam the
///   capture path shut. a late response is still retained beneath the
///   claimed ending, still cannot promote itself to success, and the
///   generation seals only after the receive has settled.
/// ```
///
/// Get it wrong and the failure is silent: an ending that is correct, over a
/// transcript missing the bytes that arrived a moment later. So the stub holds
/// its answer back, the journey cancels while it is holding, and then the whole
/// valid `finish_reason: "stop"` completion lands — after the winner has been
/// chosen and before the receive has settled.
///
/// The other half is what cowork may CLAIM. Once the request body may have left
/// the machine, a cancellation establishes that cowork stopped waiting — never
/// that the provider stopped generating, billing or logging. A local CLI worker
/// can be contained; an HTTP request that has already been sent cannot be
/// retracted by cancelling its client-side handle.
@Suite
struct CoworkStoppedWaitingIsNotTheProviderStoppingJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint
    private let environment: [String: String]

    private static let task = "CANCEL-TASK-2f60: name the smallest prime, and nothing else"
    /// The answer that lands AFTER the cancellation has won.
    private static let late = "CANCEL-LATE-ANSWER-2f60 two"
    /// The answer of a dispatch that had already finished before anybody
    /// cancelled it — the same arbitration, running the other way round.
    private static let settledAnswer = "CANCEL-SETTLED-ANSWER-2f60 two"

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "holding",
                                    replying: completionResponse(saying: Self.late),
                                    afterSeconds: 6)
        try endpoint.start()
        environment = try stage.endpointConfigured(port: endpoint.port)
    }

    /// Dispatch, cancel while the provider is still holding, then read the
    /// record back once the late answer has had time to land.
    private func cancelledWhileWaiting() throws -> (stopped: String, settled: String, id: String) {
        var dispatchID = ""
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": Self.task, "backend": "omlx/qwen",
                                             "workspace": NSNull()]) },
            { replies in
                dispatchID = identifier(replies[2])
                // Long enough for the request to have gone out and nowhere near
                // the six seconds the stub holds its answer for.
                Thread.sleep(forTimeInterval: 1.5)
                return .call(id: 3, "dispatch_cancel", ["id": dispatchID])
            },
            { _ in
                // Past the stub's delay, so the whole completion has been
                // delivered by the time this asks.
                Thread.sleep(forTimeInterval: 8)
                return .call(id: 4, "dispatch_status", ["id": dispatchID])
            },
        ], environment: environment)
        return (stopped: replies[3]?.text ?? "", settled: replies[4]?.text ?? "", id: dispatchID)
    }

    @Test func `a cancellation wins once and a later answer does not overturn it`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")

        let ending = try cancelledWhileWaiting()

        #expect(endpoint.received.contains(Self.task), """
        the request never went out, so nothing here is about a response racing a cancellation: \
        \(endpoint.received.prefix(400))
        """)
        #expect(ending.stopped.contains("state: cancelled"), """
        a cancelled endpoint dispatch did not end cancelled: \(ending.stopped.prefix(600))
        """)
        #expect(ending.settled.contains("state: cancelled"), """
        a valid `finish_reason: "stop"` completion arriving after the cancellation promoted \
        itself over the ending that had already been claimed. The terminal claim is arbitrated \
        once: \(ending.settled.prefix(600))
        """)
        #expect(!ending.settled.contains("state: succeeded"), "\(ending.settled.prefix(600))")
        #expect(!ending.settled.contains("(exit_code_only)"), """
        a cancelled endpoint dispatch is reported at the CLI's strength. The strength names the \
        worker kind's evidence channel rather than each individual fact — a CLI deadline \
        carries `exit_code_only` with no exit code read, and an endpoint ending carries \
        `finish_reason_only` with no finish reason read: \(ending.settled.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the answer that arrived after the ending is still kept beneath it`() throws {
        // The silent half. Claiming the ending and closing the evidence path are
        // two things, and a build that seals the generation the moment the
        // cancellation is claimed passes every assertion above while losing the
        // bytes that arrived a moment later.
        #expect(canaryIsAbsent)
        let ending = try cancelledWhileWaiting()

        #expect(endpoint.received.contains(Self.task),
                "the request never went out: \(endpoint.received.prefix(400))")

        let page = try outputPage(from: environment, id: ending.id, source: "stdout")
        let kept = page.bytes.map { String(decoding: $0, as: UTF8.self) }
            ?? spokenOnStdout(ending.settled)
        #expect(kept.contains(Self.late), """
        the response that landed after the cancellation was not retained. The generation may \
        seal only once the receive has settled; sealing it when the winner was chosen throws \
        away evidence cowork actually received: \(page.summary)
        """)
    }

    @Test func `the generation seals once, and only after the receive has settled`() throws {
        // "One winner, chosen once" is asserted above. This is the OTHER half of
        // the round-three watchpoint, and nothing asserted it: claiming the
        // ending and closing the evidence path are two things, and a build that
        // seals when the cancellation is claimed and seals AGAIN when the late
        // bytes land satisfies every check in this suite. It would leave two
        // immutable generations for one dispatch — one of them a lie about what
        // this dispatch produced, and a cursor into either of them valid.
        #expect(canaryIsAbsent)
        let ending = try cancelledWhileWaiting()

        // Read without throwing, so a directory that does not exist arrives as
        // "no generations" and this test fails on the count it came to check
        // rather than on a missing path.
        let home = stage.path("dispatches/\(ending.id)/output")
        let sealed = ((try? FileManager.default.contentsOfDirectory(atPath: home)) ?? [])
            .filter { $0.hasPrefix("g_") }

        #expect(sealed.count == 1, """
        this dispatch has \(sealed.count) sealed generations. Exactly one is the whole rule: \
        none means the evidence path was slammed shut when the ending was claimed, and two \
        means it was sealed at the cancellation and sealed again when the receive settled — \
        leaving an immutable record of what this dispatch produced that is missing the bytes, \
        beside another that is not. Found: \(sealed)
        """)

        let page = try outputPage(from: environment, id: ending.id, source: "stdout")
        #expect(page.state == "available", """
        the one generation is not readable, so nothing above says which moment it was sealed \
        at: \(page.summary)
        """)
        let kept = page.bytes.map { String(decoding: $0, as: UTF8.self) } ?? ""
        #expect(kept.contains(Self.late), """
        the sealed generation does not hold the response that landed after the ending — so the \
        seal happened at the moment the winner was chosen, not once the receive had settled: \
        \(page.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a cancellation arriving after the dispatch already succeeded changes nothing`()
        throws
    {
        // The SAME arbitration, run in the other order, and untested. "One
        // winner, chosen once" is symmetric: a terminal claim that has already
        // stood is not reopened by a later one. A build that special-cased
        // "cancel always wins" would pass every arm above and would rewrite a
        // finished, successful dispatch into a cancelled one the moment a
        // caller cancelled something they did not realise had finished — which
        // is the ordinary way this happens, not an exotic one.
        #expect(canaryIsAbsent)
        let answering = try StubEndpoint(
            stage, named: "already-answered",
            replying: completionResponse(saying: Self.settledAnswer))
        try answering.start()
        let station = try stage.endpointConfigured(port: answering.port)

        var dispatchID = ""
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": Self.task, "backend": "omlx/qwen",
                                             "workspace": NSNull()]) },
            { replies in
                dispatchID = identifier(replies[2])
                return .call(id: 3, "dispatch_wait", ["id": dispatchID, "timeout_seconds": 25])
            },
            // The dispatch is over and settled by here: `wait` has returned its
            // ending. This is a caller cancelling work that finished while they
            // were deciding to.
            { _ in .call(id: 4, "dispatch_cancel", ["id": dispatchID]) },
            { _ in .call(id: 5, "dispatch_status", ["id": dispatchID]) },
        ], environment: station)
        answering.stop()

        let settled = replies[3]?.text ?? ""
        let after = replies[5]?.text ?? ""

        #expect(settled.contains("state: succeeded"), """
        the dispatch did not succeed before the cancellation, so this test is not about \
        ordering at all: \(settled.prefix(600))
        """)
        #expect(after.contains("state: succeeded"), """
        a cancellation arriving AFTER the dispatch had already succeeded overturned it. The \
        terminal claim is arbitrated once and the first one stands, whichever direction the \
        race runs in: \(after.prefix(600))
        """)
        #expect(!after.contains("state: cancelled"), "\(after.prefix(600))")
        #expect(!after.contains("endpoint.remote_outcome=unknown"), """
        a dispatch whose provider demonstrably finished — cowork read its `stop` and its \
        answer — is now recorded as having an unknown remote outcome. That claim belongs to a \
        dispatch cowork stopped waiting on, and this is not one: \(after.prefix(600))
        """)
        #expect(spokenOnStdout(after).contains(Self.settledAnswer), """
        the model's answer was thrown away by a cancellation that arrived after it: \
        \(after.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the record says cowork stopped waiting and never that the provider stopped`()
        throws
    {
        // ADR 009 clause 12. A local CLI worker can be contained and observed;
        // an HTTP request that may already have been sent cannot be retracted by
        // cancelling its client-side handle. The record has to say the narrower,
        // duller thing that is actually true.
        #expect(canaryIsAbsent)
        let ending = try cancelledWhileWaiting()

        #expect(ending.settled.contains("diagnostic: endpoint.remote_outcome=unknown"), """
        the record does not say that what the provider did is unknown, so a reader takes \
        `cancelled` to mean the generation was stopped — and it may still be running, billing \
        and logging: \(ending.settled.prefix(600))
        """)
        #expect(ending.settled.contains("cancellation-cause: caller_requested"), """
        the cancellation does not name who asked, so a caller cannot tell somebody asking from \
        a shutdown or a lost owner: \(ending.settled.prefix(600))
        """)
    }
}
//: @use-case:end dispatch.endpoint.cowork_stopping_its_wait_is_never_the_provider_stopping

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
        var identifier = ""
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch", ["task": Self.task, "backend": "omlx/qwen",
                                             "workspace": NSNull()]) },
            { replies in
                identifier = replies[2]?.text ?? ""
                // Long enough for the request to have gone out and nowhere near
                // the six seconds the stub holds its answer for.
                Thread.sleep(forTimeInterval: 1.5)
                return .call(id: 3, "cancel", ["id": identifier])
            },
            { _ in
                // Past the stub's delay, so the whole completion has been
                // delivered by the time this asks.
                Thread.sleep(forTimeInterval: 8)
                return .call(id: 4, "status", ["id": identifier])
            },
        ], environment: environment)
        return (stopped: replies[3]?.text ?? "", settled: replies[4]?.text ?? "", id: identifier)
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

    @Test func `the record says cowork stopped waiting and never that the provider stopped`()
        throws
    {
        // ADR 009 clause 12. A local CLI worker can be contained and observed;
        // an HTTP request that may already have been sent cannot be retracted by
        // cancelling its client-side handle. The record has to say the narrower,
        // duller thing that is actually true.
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

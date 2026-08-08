//: @use-case:dispatch.next_call.the_directive_names_the_dispatch_it_is_about
import Foundation
import Testing

/// The journey for `dispatch.next_call.the_directive_names_the_dispatch_it_is_about`.
///
/// **Never a guess.** The directive is derived from state cowork has
/// established, about the dispatch the caller asked about — and a directive
/// naming the wrong identifier is the same class of untruth as a `wait`
/// suggested against a dispatch that already ended.
///
/// One live dispatch cannot prove it. A build that remembered the last
/// identifier it minted, or that read one out of a variable it happened to be
/// holding, is right every time there is only one. So two are staged and kept
/// live at once, and each reply is asked whose dispatch it is talking about.
///
/// The identifiers are cowork's own, opaque, and differ in nothing a fixture
/// controls — which is what makes "it named the other one" a failure the suite
/// can actually see.
@Suite
struct TheDirectiveNamesTheDispatchItIsAboutJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `two dispatches in flight are each directed to their own`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("the first"), "backend": "loiterer",
                          "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch",
                         ["task": nextCallPayload("the second"), "backend": "loiterer",
                          "workspace": NSNull()]) },
            { replies in .call(id: 4, "status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 5, "status", ["id": minted(replies, at: 3)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let first = minted(replies, at: 2)
        let second = minted(replies, at: 3)

        #expect(first != second && first.hasPrefix("d_") && second.hasPrefix("d_"),
                "two dispatches, two identifiers — the staging holds")

        // The mint replies: each names itself, and neither names the other.
        let mintedFirst = try #require(replies[2]).text
        let mintedSecond = try #require(replies[3]).text
        #expect(directive(in: mintedFirst) == NextCall.waiting(on: first), "\(mintedFirst)")
        #expect(directive(in: mintedSecond) == NextCall.waiting(on: second), "\(mintedSecond)")

        // And the reports: asked about one, answered about one.
        let readFirst = try #require(replies[4]).text
        let readSecond = try #require(replies[5]).text

        #expect(directive(in: readFirst) == NextCall.waiting(on: first), "\(readFirst)")
        #expect(directive(in: readSecond) == NextCall.waiting(on: second), "\(readSecond)")
        #expect(directive(in: readFirst)?.contains(second) != true, """
        A directive naming the other live dispatch would send a caller to wait \
        on work they never asked about, and it would look entirely correct. \
        \(readFirst)
        """)
        #expect(directive(in: readSecond)?.contains(first) != true, "\(readSecond)")
        #expect(canaryIsAbsent)
    }

    @Test func `a dispatch that has ended beside a live one still says nothing`() throws {
        #expect(canaryIsAbsent)
        // The mixed case, and the one an implementation carrying "the current
        // dispatch" in a variable gets wrong: an ended record read back while
        // another dispatch is genuinely live. The live one is the pressure; the
        // ended one is the claim.
        let pids = stage.path("pids")
        let environment = try stage.configured(
            stage.backend("loiterer",
                          running: try stage.script("loiterer", loiteringWorker(recording: pids)))
            + stage.backend("brisk",
                            running: try stage.script("brisk", NextCallWorkers.finishing(
                                saying: nextCallPayload("done before you asked")))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("the quick one"), "backend": "brisk",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { _ in .call(id: 4, "dispatch",
                         ["task": nextCallPayload("the slow one"), "backend": "loiterer",
                          "workspace": NSNull()]) },
            { replies in .call(id: 5, "status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 6, "status", ["id": minted(replies, at: 4)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let ended = try #require(replies[5]).text
        let live = try #require(replies[6]).text
        let slow = minted(replies, at: 4)

        #expect(fact("state", in: ended) == "succeeded", "\(ended)")
        #expect(NextCall.liveStates.contains(fact("state", in: live) ?? ""), "\(live)")
        #expect(directive(in: live) == NextCall.waiting(on: slow),
                "the live one is directed, so the silence below is a decision. \(live)")
        #expect(!directs(ended), """
        A record that has ended says nothing, whatever else the server is \
        holding. Reading a finished dispatch does not become a question about \
        the newest one. \(ended)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.the_directive_names_the_dispatch_it_is_about

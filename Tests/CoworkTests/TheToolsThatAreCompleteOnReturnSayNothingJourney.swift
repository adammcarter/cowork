//: @use-case:dispatch.next_call.the_tools_that_are_complete_on_return_say_nothing
import Foundation
import Testing

/// The journey for `dispatch.next_call.the_tools_that_are_complete_on_return_say_nothing`.
///
/// The directive is carried by the tools that hand back, or report on, a
/// dispatch that may still be moving. The rest carry nothing, and each has its
/// own reason:
///
/// ```
///   capabilities   complete on return — it looks and does not run
///   finish         complete on return — the conversation is closed
///   cancel         leaves nothing pending
///   list           already carries a cursor: the next call as DATA
///   output         the same
/// ```
///
/// **`list` is the one that can actually catch a bad build.** It renders
/// `state: running` rows of its own, so an implementation that appended a
/// directive wherever it printed a state would leak one into every row of every
/// page — and would do it while a live dispatch exists, which is exactly the
/// condition this suite stages. A second spelling of the next call beside a
/// cursor is also one more thing to keep true, and the two would eventually
/// disagree.
///
/// Every arm here runs with a real worker still going, so "no directive" is
/// measured under the condition that would produce one.
@Suite
struct TheToolsThatAreCompleteOnReturnSayNothingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The three read-only tools, asked while a worker is live. Parameterised
    /// because the claim is identical and only the call differs.
    enum Reader: String, CaseIterable, Sendable {
        case list, capabilities, output

        func asking(about id: String) -> Message {
            switch self {
            case .list: .call(id: 3, "list", [:])
            case .capabilities: .call(id: 3, "capabilities", [:])
            case .output: .call(id: 3, "output", ["id": id, "source": "stdout"])
            }
        }
    }

    @Test(arguments: Reader.allCases)
    func `a tool that is complete on return carries no directive`(_ reader: Reader) throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("something to be live about"),
                          "backend": "loiterer", "workspace": NSNull()]) },
            { replies in reader.asking(about: minted(replies, at: 2)) },
            { replies in .call(id: 4, "status", ["id": minted(replies, at: 2)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let answer = try #require(replies[3])
        let carrier = try #require(replies[4]).text

        // The control. Without it, an implementation that emits no directive
        // anywhere at all passes every assertion below.
        #expect(directs(carrier), """
        A live dispatch really is there and a carrying tool really is directing \
        a caller to it — so the silence asserted next is a decision rather than \
        an absence. \(carrier)
        """)
        #expect(!answer.isError, "\(answer.text)")
        #expect(directiveLines(in: answer.text).isEmpty, """
        `\(reader.rawValue)` is complete on return, or already carries the next \
        call as data. \(answer.text)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `every row of a listing states a state and none of them states a directive`() throws {
        #expect(canaryIsAbsent)
        // Three live dispatches, so a per-row leak has three chances to show and
        // "the page has no directive" is a claim about rows rather than about a
        // page that happened to hold one row.
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch", ["task": nextCallPayload("one"),
                                             "backend": "loiterer", "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch", ["task": nextCallPayload("two"),
                                             "backend": "loiterer", "workspace": NSNull()]) },
            { _ in .call(id: 4, "dispatch", ["task": nextCallPayload("three"),
                                             "backend": "loiterer", "workspace": NSNull()]) },
            { _ in .call(id: 5, "list", [:]) },
            { replies in .call(id: 6, "status", ["id": minted(replies, at: 2)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let page = try #require(replies[5]).text
        let carrier = try #require(replies[6]).text

        #expect(directs(carrier), """
        THE CONTROL. One of these three records really is being directed about, \
        by a tool that carries it — so an empty page below is a decision rather \
        than a build that emits nothing anywhere. \(carrier)
        """)
        let rows = page.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { $0.hasPrefix("id: ") }
        let states = page.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { $0.hasPrefix("state: ") }

        #expect(rows.count == 3, "the staging holds: three records to leak into. \(page)")
        #expect(states.count == 3, """
        and every one of them renders a state — which is precisely the line a \
        naive build would hang a directive off. \(page)
        """)
        #expect(directiveLines(in: page).isEmpty, """
        A listing already carries a cursor: the next call expressed as data \
        rather than as a name. A second spelling beside it is one more thing to \
        keep true. \(page)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `cancel and finish leave nothing pending and say nothing`() throws {
        #expect(canaryIsAbsent)
        // Both tools answer with the record they just settled, so both replies
        // are ALREADY terminal — and this arm therefore cannot tell "cancel does
        // not carry a directive" apart from "the record it renders has ended".
        // Said out loud rather than implied: the `list` arm above is the one
        // that separates the two, and it is the reason this suite exists.
        let pids = stage.path("pids")
        let cancelling = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let stopped = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("stop me"), "backend": "loiterer",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 4, "cancel", ["id": minted(replies, at: 2)]) },
        ], environment: cancelling)
        defer { stopSurvivors(processesRecorded(in: pids)) }

        let closing = try stage.configured(stage.interactiveBackend(
            "chatty", running: try stage.script("chatty", echoingSessionWorker)))
        let closed = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("turn one"), "backend": "chatty",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "finish",
                               ["id": minted(replies, at: 2), "expected_turn_id": 1]) },
        ], environment: closing)

        let live = try #require(stopped[3]).text
        let cancelled = try #require(stopped[4]).text
        let held = try #require(closed[3]).text
        let finished = try #require(closed[4])

        #expect(directs(live) && directs(held), """
        THE CONTROL, both halves: the dispatch really was being directed before \
        it was cancelled, and the session really was being directed before it \
        was closed. \(live)\n\(held)
        """)
        #expect(fact("state", in: cancelled) == "cancelled",
                "the staging holds. \(cancelled)")
        #expect(!directs(cancelled), "a cancellation leaves nothing pending. \(cancelled)")
        #expect(!finished.isError, "\(finished.text)")
        #expect(fact("state", in: finished.text) == "succeeded", "\(finished.text)")
        #expect(!directs(finished.text),
                "and a closed conversation is complete on return. \(finished.text)")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.the_tools_that_are_complete_on_return_say_nothing

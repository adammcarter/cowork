//: @use-case:dispatch.model.a_credited_row_takes_an_effort
import Foundation
import Testing

/// A row that carries a credential AND takes an effort takes the effort.
///
/// **Measured 2026-09-03.** `backend_list` said `effort: accepted` for a row
/// declaring `effort_args` and `credential`; `dispatch_start` naming an effort
/// on that same row was refused `dispatch.effort_not_declared`. Two tools
/// disagreeing about one row, and the caller's only way out was to bake the
/// effort into the row's static args — the pinning the effort mechanism exists
/// to remove.
///
/// The cause was a rebuild. Admitting a credential rebuilt the descriptor field
/// by field and had been missing two fields for a day, commented as a known
/// gap "because nothing configured today has both". Then a row had both.
/// `backend_list` reads the row BEFORE that rebuild; dispatch read it after.
///
/// Driven against the real binary through both tools, because that is where
/// the disagreement lived — a unit test on the descriptor would not have seen
/// which tool read which copy.
@Suite
struct ACreditedRowTakesAnEffortJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The row: a credential, a model, and an effort, all three. The worker
    /// writes its argv down so the effort's arrival is read rather than trusted.
    private func station() throws -> [String: String] {
        try stage.creditedStation("credited", worker: """
        argv=""
        for argument in "$@"; do argv="$argv<$argument>"; done
        printf '{"argv":"%s"}\\n' "$argv"
        exit 0
        """, secret: "sk-fake-credential-for-this-journey", extraRows: "")
    }

    private func withEffortArgs(_ environment: [String: String]) throws -> [String: String] {
        // The staging helper writes the row; the effort mechanism is appended
        // to it in place so the row under test is the one the helper wrote.
        let configuration = try #require(environment["COWORK_CONFIG"])
        var text = try String(contentsOfFile: configuration, encoding: .utf8)
        let marker = "[cli.credited]\n"
        let at = try #require(text.range(of: marker))
        text.insert(contentsOf: "effort_args = [\"--effort\", \"{effort}\"]\n", at: at.upperBound)
        try text.write(toFile: configuration, atomically: true, encoding: .utf8)
        return environment
    }

    @Test func `backend_list and dispatch_start agree that the row takes an effort`() throws {
        let environment = try withEffortArgs(try station())

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "backend_list", ["backend": "credited"]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "write your argv down",
                          "backend": "credited", "effort": "xhigh", "workspace": NSNull()]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": dispatched(replies, at: 3), "timeout_seconds": 20]) },
            { replies in .call(id: 5, "dispatch_status", ["id": dispatched(replies, at: 3)]) },
        ], environment: environment)

        let listed = try #require(replies[2]).text
        #expect(fact("effort", in: listed) == "accepted",
                "the row declares effort_args and the listing did not say so: \(listed)")

        let started = try #require(replies[3])
        #expect(!started.isError, """
            `backend_list` says `effort: accepted` and `dispatch_start` refused the effort. Two \
            tools disagree about one row, and a caller has no honest move: \(started.text)
            """)

        let closed = try #require(replies[5]).text
        #expect(fact("effort", in: closed) == "xhigh", "\(closed)")
        #expect(spokenOnStdout(closed).contains("<--effort><xhigh>"), """
            the effort was accepted and recorded, and never reached the worker: \
            \(spokenOnStdout(closed))
            """)
    }
}
//: @use-case:end dispatch.model.a_credited_row_takes_an_effort

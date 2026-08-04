//: @use-case:dispatch.observe.an_unknown_identifier_is_refused_and_reading_changes_nothing
import Foundation
import Testing

/// The journey for `dispatch.observe.an_unknown_identifier_is_refused_and_reading_changes_nothing`.
///
/// The row claims three answers stay distinct: an identifier nobody issued is
/// REFUSED by name, a record cowork cannot read is a FAULT, and reading a live
/// dispatch changes nothing about it. The first two are the ones a plausible
/// empty answer would blur — an orchestrator that lost track of an identifier
/// and a store that has gone wrong need opposite responses, and only one of
/// them is the caller's to fix.
///
/// The read-changes-nothing half needs a real worker: it is only meaningful
/// while something is genuinely running to be disturbed, and a stub is
/// unchanged by everything.
@Suite
struct UnknownIdentifierJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `an identifier nobody issued is refused by name on every tool that takes one`()
        throws
    {
        let environment = try stage.configured(
            stage.backend("any", running: try stage.script("any", "printf 'done'")))

        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "status", ["id": "d_nobody-issued-this"]),
                               .call(id: 3, "wait",
                                     ["id": "d_nobody-issued-this", "timeout_seconds": 5]),
                               .call(id: 4, "cancel", ["id": "d_nobody-issued-this"])],
                              environment: environment)

        for reply in [2, 3, 4] {
            let refused = try #require(replies[reply])
            #expect(refused.isError)
            #expect(refused.text.hasPrefix("refused: "),
                    "the caller's to correct, and machine-readably so")
            #expect(refused.text.contains("no such dispatch: d_nobody-issued-this"),
                    "never an empty record that might mean something")
        }
    }

    @Test func `reading a running dispatch twice gives the same answer and leaves it running`()
        throws
    {
        let environment = try stage.configured(
            stage.backend("slow", running: try stage.script("slow", "sleep 4\nprintf 'in the end'")))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "keep going", "backend": "slow", "workspace": NSNull()]) },
            { replies in .call(id: 3, "status", ["id": replies[2]?.text ?? ""]) },
            { replies in .call(id: 4, "status", ["id": replies[2]?.text ?? ""]) },
            { replies in .call(id: 5, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 30]) },
        ], environment: environment)

        let once = try #require(replies[3]).text
        let twice = try #require(replies[4]).text
        #expect(once == twice, "reading is not a way of changing anything")
        #expect(twice.contains("state: running") || twice.contains("state: launching"))

        // The dispatch reaches the ending it was always going to reach, which
        // is what proves the reads were free.
        let eventual = try #require(replies[5]).text
        #expect(eventual.contains("state: succeeded"))
        #expect(spokenOnStdout(eventual) == "in the end")
    }

    @Test func `a record cowork cannot read is a fault, not an absent dispatch`() throws {
        // Damaged on disk after the run, then read back by a second cowork —
        // which is the only way the two answers can be told apart at all. An
        // unreadable record answered as `no such dispatch` would tell a caller
        // its work never existed, when what happened is that the store broke.
        let environment = try stage.configured(
            stage.backend("quick", running: try stage.script("quick", "printf 'done'")))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "something worth losing", "backend": "quick",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 20]) },
        ], environment: environment)

        let identifier = try #require(replies[2]).text
        let record = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))
            .appendingPathComponent(identifier)
            .appendingPathComponent("record.json")
        try "{ this was a record once".write(to: record, atomically: true, encoding: .utf8)

        let read = try ask([.initialize, .initialized,
                            .call(id: 2, "status", ["id": identifier])],
                           environment: environment)

        let answer = try #require(read[2])
        #expect(answer.isError)
        #expect(answer.text.hasPrefix("fault: "),
                "cowork failing at its own job, not the caller naming something absent")
        #expect(!answer.text.contains("no such dispatch"))
    }
}
//: @use-case:end dispatch.observe.an_unknown_identifier_is_refused_and_reading_changes_nothing

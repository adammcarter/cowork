//: @use-case:dispatch.next_call.the_directive_names_the_dispatch_it_is_about
import Foundation
import Testing

/// The journey for `dispatch.next_call.the_directive_names_the_dispatch_it_is_about`.
///
/// **Never a guess.** The directive is derived from state cowork has
/// established, about the dispatch the caller asked about — and one naming the
/// wrong identifier is the same class of untruth as a `wait` suggested against a
/// dispatch that already ended.
///
/// One live dispatch cannot prove it. A build that remembered the last
/// identifier it minted, or read one out of a variable it happened to be
/// holding, is right every time there is only one. So two are kept live at once,
/// and each reply is asked whose dispatch it is talking about.
///
/// **And one arm goes further, because "it named the other one" has a second
/// route in.** A caller can put dispatch A's identifier inside dispatch B's
/// task, where it is rendered verbatim in B's own reply. A build deriving the
/// directive from the record is unmoved; one scraping something identifier-shaped
/// out of the rendering picks up A and directs a caller to work they never asked
/// about — and it looks entirely correct.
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("the first"), "backend": "loiterer",
                          "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("the second"), "backend": "loiterer",
                          "workspace": NSNull()]) },
            { replies in .call(id: 4, "dispatch_status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 5, "dispatch_status", ["id": minted(replies, at: 3)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let first = minted(replies, at: 2)
        let second = minted(replies, at: 3)

        #expect(first != second && first.hasPrefix("d_") && second.hasPrefix("d_"),
                "two dispatches, two identifiers — the staging holds")

        let mintedFirst = try #require(replies[2]).text
        let mintedSecond = try #require(replies[3]).text
        #expect(directive(in: mintedFirst) == NextCall.waiting(on: first), "\(mintedFirst)")
        #expect(directive(in: mintedSecond) == NextCall.waiting(on: second), "\(mintedSecond)")

        let readFirst = try #require(replies[4]).text
        let readSecond = try #require(replies[5]).text
        #expect(directive(in: readFirst) == NextCall.waiting(on: first), "\(readFirst)")
        #expect(directive(in: readSecond) == NextCall.waiting(on: second), "\(readSecond)")
        #expect(directive(in: readFirst)?.arguments["id"] != second, """
        A directive naming the other live dispatch would send a caller to wait on \
        work they never asked about, and it would look entirely correct. \(readFirst)
        """)

        // `next-for` names the same dispatch the call does. It is NOT tested as
        // an omission control and must not be — round two, finding 2 killed that
        // reading, because `next-for` without `next` is *defined* as "nothing
        // advances this one", so the omission it was meant to catch is once
        // again the intended encoding.
        #expect(fact(NextCall.about, in: readFirst) == first
                && fact(NextCall.about, in: readSecond) == second,
                "the dispatch a directive is about, named beside it. \(readFirst)")
        #expect(canaryIsAbsent)
    }

    @Test func `one dispatch's identifier inside another's task directs nobody anywhere`()
        throws
    {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("the one being impersonated"),
                          "backend": "loiterer", "workspace": NSNull()]) },
            // B's task NAMES A. Composed from the reply, so it is A's real
            // identifier and not something identifier-shaped.
            { replies in .call(id: 3, "dispatch_start",
                               ["intent": "a journey dispatch", "task": "\(nextCallPayload("about")) \(minted(replies, at: 2))",
                                "backend": "loiterer", "workspace": NSNull()]) },
            { replies in .call(id: 4, "dispatch_status", ["id": minted(replies, at: 3)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let impersonated = minted(replies, at: 2)
        let asking = minted(replies, at: 3)
        let read = try #require(replies[4]).text

        #expect(impersonated != asking, "two dispatches. \(read)")
        #expect(read.contains(impersonated), """
        the fixture landed: A's identifier really is rendered inside B's reply, \
        where anything scraping the text can find it. \(read)
        """)
        #expect(directive(in: read) == NextCall.waiting(on: asking), """
        Derived from the RECORD. A build reading an identifier back out of its \
        own rendering directs this caller to a dispatch they never asked about, \
        and nothing about the reply looks wrong. \(read)
        """)
        #expect(fact(NextCall.about, in: read) == asking, "\(read)")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.the_directive_names_the_dispatch_it_is_about

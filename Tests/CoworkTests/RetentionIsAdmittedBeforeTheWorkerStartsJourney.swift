//: @use-case:dispatch.output.retention_is_admitted_before_the_worker_starts
import Foundation
import Testing

/// The journey for `dispatch.output.retention_is_admitted_before_the_worker_starts`.
///
/// A per-source ring is bounded. A thousand dispatches each holding two of them
/// is not: at eight mebibytes a source that is sixteen gibibytes committed
/// before cowork's own overhead, and a supervisor killed for memory is a
/// supervisor that erases every volatile ring it was holding and interferes
/// with every unrelated dispatch it was watching.
///
/// So the commitment is system-wide and it is taken BEFORE the worker exists.
/// A dispatch that cannot be given its rings is told so — either refused, or
/// started with capture explicitly disabled for a named resource reason. What
/// it must never be is silently given less than it was promised after the fact.
@Suite
struct RetentionIsAdmittedBeforeTheWorkerStartsJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The retention vocabulary, spelled once. Three numbers, because they are
    /// three different resources: what one channel may hold in memory, what
    /// every live capture on this machine may hold between them, and what the
    /// sealed generations may occupy on the disk.
    private func retention(perSource: String, total: String, sealed: String = "67108864")
        -> String
    {
        """
        [retention]
        live_bytes_per_source = \(perSource)
        live_bytes_total = \(total)
        sealed_bytes_total = \(sealed)

        """
    }

    private var coherent: String { retention(perSource: "262144", total: "1048576") }

    private func serving(_ backends: String) throws -> Outcome {
        try run([.initialize, .initialized, .request(id: 2, method: "tools/list")],
                environment: try stage.configured(backends))
    }

    private func worker(_ name: String, _ body: String) throws -> String {
        stage.backend(name, running: try stage.script(name, body))
    }

    @Test func `a coherent retention configuration is served`() throws {
        let outcome = try serving(try worker("quiet", "exit 0") + coherent)

        #expect(outcome.replies[2] != nil, """
        the retention budgets are configuration cowork must READ. a file it refuses is a \
        machine with no retention policy at all, which is the opposite of a bounded one. \
        it exited \(outcome.exitStatus.map(String.init) ?? "not at all")
        """)
        #expect(outcome.exitStatus == nil, "and it kept serving")
    }

    @Test(arguments: ["0", "-1", "99999999999999999999"])
    func `a budget that bounds nothing stops the server rather than being clamped`(
        value: String
    ) throws {
        // Zero, negative and overflowing are refused where they were written,
        // exactly as a row's ceiling is. A user who wrote one meant something,
        // and cowork guessing which would be a limit nobody chose. The coherent
        // file is loaded first in the same test, because a build that refuses
        // EVERY retention table would otherwise pass this on a technicality.
        #expect(try serving(try worker("quiet", "exit 0") + coherent).replies[2] != nil,
                "the coherent file must load, or the refusal below proves nothing")

        let outcome = try serving(try worker("quiet2", "exit 0")
            + retention(perSource: value, total: "1048576"))
        #expect(outcome.replies[2] == nil, "nothing answers")
        #expect(outcome.exitStatus == 78, "EX_CONFIG — the file was what was wrong")
    }

    @Test func `a ring larger than the whole live commitment is refused at load`() throws {
        // The inequality is checked rather than described as coherent: one
        // source can never be allowed to promise more than every source
        // together may hold.
        #expect(try serving(try worker("quiet", "exit 0") + coherent).replies[2] != nil,
                "the coherent file must load, or the refusal below proves nothing")

        let outcome = try serving(try worker("quiet2", "exit 0")
            + retention(perSource: "2097152", total: "1048576"))
        #expect(outcome.replies[2] == nil)
        #expect(outcome.exitStatus == 78)
    }

    @Test func `a dispatch that cannot be given its rings is told, not quietly given less`() throws {
        #expect(canaryIsAbsent)
        // Room for one dispatch's two rings and nothing more, so the second
        // dispatch is the one the admission decision is about.
        let environment = try stage.configured(
            try worker("pair", """
            printf 'OUTPUT JOURNEY: one of a pair\\n'
            sleep 3
            """) + retention(perSource: "65536", total: "131072"))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: the first pair of rings", "backend": "pair",
                          "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: the rings that do not fit", "backend": "pair",
                          "workspace": NSNull()]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": identifier(replies[3]), "timeout_seconds": 30]) },
        ], environment: environment)

        let second = try #require(replies[3])
        if second.isError {
            #expect(second.text.hasPrefix("refused: "), """
            a caller that required retention and cannot have it is refused BEFORE anything is \
            spawned, by name: \(second.text)
            """)
        } else {
            // The other admitted answer: it runs, and says out loud that
            // nothing is being kept. Silence here would be a caller believing
            // they have a transcript coming.
            let page = try outputPage(from: environment, id: identifier(second), source: "stdout")
            #expect(page.state == "capture_disabled", """
            the second dispatch was neither refused nor told its capture was off, so it was \
            silently given less than the first: \(page.summary)
            """)
            #expect(page.reason == "resource_limit", "\(page.summary)")
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.output.retention_is_admitted_before_the_worker_starts

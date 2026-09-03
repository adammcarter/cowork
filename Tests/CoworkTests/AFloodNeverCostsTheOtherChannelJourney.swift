//: @use-case:dispatch.output.a_flood_on_one_channel_never_costs_the_other
import Foundation
import Testing

/// The journey for `dispatch.output.a_flood_on_one_channel_never_costs_the_other`.
///
/// Two failures wear the same disguise here, and a real flood down a real pipe
/// is the only thing that tells either of them apart from a build that works:
///
/// ```
///   ONE GLOBAL TAIL       the fatal stderr line is evicted by the stdout
///                         noise that arrived after it — the message the
///                         whole tail-first design exists to preserve
///
///   A PER-CHUNK ENQUEUE   the ring is bounded only AFTER the queued work
///                         reaches it, so every pending chunk still holds
///                         its own Data and memory grows without bound in
///                         front of the bound
/// ```
///
/// The second is invisible to a small run and to every unit test: a queue that
/// returns immediately looks exactly like a synchronous append until a producer
/// outruns its consumer. So the worker floods, hard, and the accounting has to
/// come back exact on the other side.
@Suite
struct AFloodNeverCostsTheOtherChannelJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Four megabytes on stdout, one short fatal line on stderr before it, and
    /// the last word written immediately before the process exits.
    private var floodingWorker: String {
        """
        printf 'OUTPUT JOURNEY: the fatal line nobody may lose\\n' >&2
        yes 'OUTPUT JOURNEY: noise that arrived afterwards' | head -c 4000000
        printf 'OUTPUT JOURNEY: the last word before exit\\n'
        """
    }

    /// One flooded run: what to ask about it, where to ask, and how long the
    /// whole thing took — the last because a supervisor that sits down inside a
    /// read callback is only visible as time.
    private struct FloodedRun {
        let id: String
        let environment: [String: String]
        let seconds: TimeInterval
    }

    private func flooded(_ name: String) throws -> FloodedRun {
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, floodingWorker)))
        let started = Date()
        let ran = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: flood one channel", "backend": name,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 60]) },
        ], environment: environment)
        let id = identifier(ran.replies[2])
        #expect(try #require(ran.replies[3]).text.contains("state: succeeded"),
                "the worker finished, so nothing below is about a run that wedged")
        return FloodedRun(id: id, environment: environment,
                          seconds: Date().timeIntervalSince(started))
    }

    @Test func `the fatal line on the quiet channel survives the other channel's flood`() throws {
        #expect(canaryIsAbsent)
        let run = try flooded("floodstderr")

        let page = try outputPage(from: run.environment, id: run.id, source: "stderr")
        #expect(page.state == "available", "\(page.summary)")
        #expect(page.bytesEvicted == "0", """
        one short line on its own channel was evicted. a channel has its own retained tail \
        precisely so that another channel's noise cannot take it: \(page.summary)
        """)
        let said = String(decoding: page.bytes ?? Data(), as: UTF8.self)
        #expect(said.contains("OUTPUT JOURNEY: the fatal line nobody may lose"))
        #expect(canaryIsAbsent)
    }

    @Test func `the flooded channel keeps a bounded tail and states its exact loss`() throws {
        let run = try flooded("floodstdout")

        let page = try outputPage(from: run.environment, id: run.id, source: "stdout")
        let read = try #require(Int(page.bytesRead ?? ""), "bytes-read: \(page.summary)")
        let kept = try #require(Int(page.bytesRetained ?? ""), "bytes-retained: \(page.summary)")
        let dropped = try #require(Int(page.bytesEvicted ?? ""), "bytes-evicted: \(page.summary)")

        #expect(read >= 4_000_000, "four megabytes went down the pipe, and \(read) were counted")
        #expect(kept < read, "everything was kept, so nothing here was bounded at all")
        #expect(read - kept == dropped,
                "read \(read), kept \(kept), and reported \(dropped) dropped")
        #expect(page.end == "eof")
        #expect(page.suffix == "complete")
    }

    @Test func `the last bytes before the worker exits are retained`() throws {
        // The bytes most worth keeping and the easiest to lose: written into the
        // pipe microseconds before the process goes, so a capture that stops at
        // the exit notice rather than at end-of-file drops exactly the line a
        // dying worker used to explain itself.
        let run = try flooded("floodtail")

        let page = try outputPage(from: run.environment, id: run.id, source: "stdout")
        let tail = String(decoding: page.bytes ?? Data(), as: UTF8.self)
        #expect(tail.contains("OUTPUT JOURNEY: the last word before exit"), """
        the tail is the useful end, and the last thing written is the end of it
        """)
    }

    @Test func `cowork never slows the worker down to keep its own books`() throws {
        // The invariant that cannot be waived: cowork observes a dispatch and
        // reports what became of it. A supervisor that stalls inside a read
        // callback fills the kernel pipe, blocks the worker, and then reports on
        // a run that only went that way because cowork interfered.
        //
        // A wall clock is a blunt instrument and it is the honest one available
        // from out here: four megabytes through a pipe is well under a second of
        // real work, so a run that takes tens of seconds is a run something sat
        // down inside.
        let run = try flooded("floodclock")

        #expect(run.seconds < 30, """
        four megabytes took \(Int(run.seconds)) seconds end to end. a quadratic append or a \
        blocking delivery closure is what that looks like from outside.
        """)
    }
}
//: @use-case:end dispatch.output.a_flood_on_one_channel_never_costs_the_other

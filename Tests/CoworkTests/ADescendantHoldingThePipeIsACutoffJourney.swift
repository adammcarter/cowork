//: @use-case:dispatch.output.a_descendant_holding_the_pipe_is_a_cutoff_not_an_ending
import Foundation
import Testing

/// The journey for
/// `dispatch.output.a_descendant_holding_the_pipe_is_a_cutoff_not_an_ending`.
///
/// The read path cannot tell EOF from a fault today: the source cancels
/// silently for a hard read error and cancels for end-of-file too, so a sealer
/// asked "did I drain everything?" has nothing to read the answer off. That is
/// the one question sealing exists to answer.
///
/// A helper holding the write end open is the case where the difference is
/// visible from outside. Cowork must not wait for an end-of-file the helper
/// will never send — so it drains what it can and stops — and having stopped, it
/// must not then describe what it has as a channel that ended. The bytes are
/// good; the CLAIM about what follows them is what would be false.
@Suite
struct ADescendantHoldingThePipeIsACutoffJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a channel a helper still holds is a cutoff with an unknown suffix`() throws {
        #expect(canaryIsAbsent)
        let survivors = stage.path("helpers")
        // `set -m` gives the background job its own process group, so the helper
        // survives the group cowork kills — without that the SIGKILL closes the
        // pipe and this journey passes for the wrong reason.
        let worker = try stage.script("leaky", """
        set -m
        sleep 30 &
        printf '%s\\n' "$!" > '\(survivors)'
        printf 'OUTPUT JOURNEY: what I said before I left\\n'
        printf 'OUTPUT JOURNEY: and this channel really did end\\n' >&2
        """)
        let environment = try stage.configured(stage.backend("leaky", running: worker))

        let started = Date()
        let ran = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: leave a helper holding the pipe",
                          "backend": "leaky", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 40]) },
        ], environment: environment)
        let took = Date().timeIntervalSince(started)

        let helpers = processesRecorded(in: survivors)
        defer { stopSurvivors(helpers) }
        #expect(!helpers.isEmpty, "the worker never recorded a helper")
        #expect(helpers.allSatisfy(stillRunning),
                "the helper had already gone, so nothing was holding the pipe open")
        #expect(took < 30, "the run returned when the worker exited, not when the helper did")

        let id = identifier(ran.replies[2])
        let page = try outputPage(from: environment, id: id, source: "stdout")
        #expect(page.state == "available", "the bytes that did arrive are still readable")
        #expect(page.end == "forced_cutoff", """
        cowork stopped listening; the channel did not end. calling this `eof` would claim the \
        worker had finished speaking, which is the one thing nobody here observed: \
        \(page.summary)
        """)
        #expect(page.suffix == "unknown", """
        a forced cutoff carries an unknown suffix by construction — only a clean end-of-file \
        makes retained bytes a complete one: \(page.summary)
        """)
        let said = String(decoding: page.bytes ?? Data(), as: UTF8.self)
        #expect(said.contains("OUTPUT JOURNEY: what I said before I left"),
                "and what the worker did say is still there")
        #expect(canaryIsAbsent)
    }

    @Test func `the channel that did end is still accounted complete`() throws {
        // Per channel, not per run. The helper inherited stdout and nothing
        // else, so stderr reached a genuine end-of-file — and reporting the
        // whole run as cut off would throw away a fact cowork actually has.
        let survivors = stage.path("helpers-two")
        // The helper is given its own stderr, so it inherits the worker's stdout
        // and NOT its stderr. Without that redirection it would hold both, and
        // the run would have no cleanly-ended channel to prove anything with.
        let worker = try stage.script("halfleaky", """
        set -m
        sleep 30 2>/dev/null &
        printf '%s\\n' "$!" > '\(survivors)'
        printf 'OUTPUT JOURNEY: this channel ended properly\\n' >&2
        """)
        let environment = try stage.configured(stage.backend("halfleaky", running: worker))

        let ran = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: hold one channel open",
                          "backend": "halfleaky", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 40]) },
        ], environment: environment)
        let helpers = processesRecorded(in: survivors)
        defer { stopSurvivors(helpers) }

        let id = identifier(ran.replies[2])
        let page = try outputPage(from: environment, id: id, source: "stderr")
        #expect(page.end == "eof", "\(page.summary)")
        #expect(page.suffix == "complete", "\(page.summary)")
    }
}
//: @use-case:end dispatch.output.a_descendant_holding_the_pipe_is_a_cutoff_not_an_ending

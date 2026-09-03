//: @use-case:dispatch.output.nothing_is_readable_until_the_worker_is_terminal
import Foundation
import Testing

/// The journey for `dispatch.output.nothing_is_readable_until_the_worker_is_terminal`.
///
/// The design says two things that look compatible and are not: nothing is
/// public during execution, and the generation is sealed at "EOF plus
/// settlement". A worker can close both its channels in its first second and
/// then compute for an hour — so sealing on EOF alone would publish a running
/// dispatch's output, which is exactly the boundary the sealed-only shape
/// exists to hold.
///
/// So the gate is BOTH: the worker terminal, and every capture source settled.
/// A worker that closes early and keeps going is the only fixture that can tell
/// the two apart, and it needs a real process to close a real descriptor.
@Suite
struct NothingIsReadableUntilTerminalJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A worker that speaks, closes both channels, leaves a mark to say it has,
    /// and then keeps running for long enough to be asked about.
    ///
    /// The mark is a file rather than a sleep in the test, because a sleep long
    /// enough to be reliable is long enough to make the suite slow, and one
    /// short enough to be quick is a race that fails on a loaded machine.
    private func closesEarly(marking closed: String, seconds: Int) -> String {
        """
        printf 'OUTPUT JOURNEY: said before the close\\n'
        printf 'OUTPUT JOURNEY: and on the other channel\\n' >&2
        exec 1>&- 2>&-
        printf 'closed\\n' > '\(closed)'
        sleep \(seconds)
        """
    }

    /// Wait for the worker to say it has closed its channels. Bounded, because a
    /// journey that waited for ever on a mark that never arrives would report a
    /// timeout instead of whatever actually went wrong.
    private func awaitMark(_ path: String, within seconds: TimeInterval = 15) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: path) { return true }
            usleep(5000)
        }
        return false
    }

    @Test func `a dispatch that has not ended has nothing to read`() throws {
        #expect(canaryIsAbsent)
        let closed = stage.path("channels-closed")
        let environment = try stage.configured(
            stage.backend("earlyclose", running: try stage.script(
                "earlyclose", closesEarly(marking: closed, seconds: 6))))

        // One session throughout: the process that started the worker is the one
        // supervising it, and it is the only one that can be asked while the
        // worker is still there.
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: close early, keep working",
                          "backend": "earlyclose", "workspace": NSNull()]) },
            { replies in
                _ = self.awaitMark(closed)
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
            { replies in .call(id: 4, "dispatch_output",
                               ["id": identifier(replies[2]), "source": "stdout"]) },
        ], environment: environment)

        #expect(try #require(replies[3]).text.contains("state: running"), """
        both channels reached end-of-file and the worker is still there — which is the \
        whole fixture, and without it the read below proves nothing.
        """)

        let answer = try #require(replies[4])
        let page = OutputPage(answer)
        #expect(page.state == "not_ready", "\(page.summary)")
        #expect(page.bytes == nil, "a running dispatch published bytes")
        #expect(page.cursor == nil, "and a continuation into a generation that is not sealed")
        #expect(!page.raw.contains("said before the close"),
                "pipes reaching end-of-file is not the worker ending")
        #expect(canaryIsAbsent)
    }

    @Test func `bytes written before the channels closed are there once the worker ends`() throws {
        let closed = stage.path("channels-closed-then-ends")
        let environment = try stage.configured(
            stage.backend("earlydone", running: try stage.script(
                "earlydone", closesEarly(marking: closed, seconds: 2))))

        let ran = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "OUTPUT JOURNEY: close early, then finish",
                          "backend": "earlydone", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)
        let id = identifier(ran.replies[2])
        #expect(ran.exitStatus == 0, "the first process left cleanly")

        let page = try outputPage(from: environment, id: id, source: "stdout")
        #expect(page.state == "available", "\(page.summary)")
        #expect(page.end == "eof", "the channel really did end, early or not")
        let said = String(decoding: page.bytes ?? Data(), as: UTF8.self)
        #expect(said.contains("OUTPUT JOURNEY: said before the close"))
    }
}
//: @use-case:end dispatch.output.nothing_is_readable_until_the_worker_is_terminal

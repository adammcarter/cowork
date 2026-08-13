import Foundation
import Testing
@testable import CoworkKit

/// A hard read failure and a clean end-of-file are the same silence from
/// outside, and telling them apart is the whole reason capture is typed.
///
/// `.eof` is the only ending that makes retained bytes a COMPLETE suffix of
/// what the worker said. A `read(2)` that failed non-retryably lost an unknown
/// amount after the last byte that arrived — so a page built from those bytes
/// must not claim to be the end of the answer, however many bytes it holds and
/// however healthy the count looks.
///
/// This is the one arm of the typed contract a real pipe cannot stage: a kernel
/// cannot be asked to return `EIO` on demand. Everything else — bytes, an
/// end-of-file, a supervisor cutoff — is exercised over real descriptors by the
/// journeys. This is the arm that needs a double, and going untested is how a
/// fault comes to be reported as an ending.
@Suite
struct AReadFaultIsNotAnEndingTests {

    @Test(arguments: [EIO, EBADF, EPIPE])
    func `a channel that failed to read is never a complete suffix`(fault: Int32) {
        let ending = CaptureEnding.readFault(errno: fault)

        #expect(!ending.suffixIsComplete, """
            errno \(fault) lost an unknown amount after the last byte that
            arrived, so the bytes retained are not the end of anything
            """)
        #expect(ending.name == "read_fault",
                "and the page says which of the four endings it was")
    }

    @Test func `only an end of file makes the retained bytes complete`() {
        // Stated as the whole vocabulary rather than one case, so an ending
        // added later has to decide this question deliberately instead of
        // inheriting an answer from whichever case it was pasted from.
        #expect(CaptureEnding.eof.suffixIsComplete)
        #expect(!CaptureEnding.readFault(errno: EIO).suffixIsComplete)
        #expect(!CaptureEnding.forcedCutoff.suffixIsComplete)
        #expect(!CaptureEnding.ownerLost.suffixIsComplete)
    }

    @Test func `a read fault carries its errno back through the record`() throws {
        // The number survives a round trip, because "the read failed" and "the
        // read failed with EBADF" are different amounts of help to whoever is
        // holding a truncated answer and deciding whether to rerun the work.
        let restored = try #require(CaptureEnding.named("read_fault", errno: EBADF))

        #expect(restored == .readFault(errno: EBADF))
        #expect(restored != .readFault(errno: EIO),
                "two faults are not one fault")
    }

    @Test func `a source can deliver a read fault as its one terminal event`() {
        // The typed contract in miniature: every byte, then EXACTLY ONE
        // terminal event, and nothing after it. Staged on the double because a
        // real descriptor cannot be made to fail on request — which is exactly
        // why this arm would otherwise ship unexercised.
        let events = RecordingProcessEventSource()
        let seen = Collected()

        events.onStream(descriptor: 7) { seen.record($0) }
        events.offer(Data("OUTPUT: everything before the fault".utf8), on: 7)
        events.end(.failed(errno: EIO), on: 7)

        #expect(seen.bytes == "OUTPUT: everything before the fault",
                "the bytes that did arrive are still the bytes that arrived")
        #expect(seen.terminals.count == 1, "exactly one ending, never two")
        guard case .failed(let errno)? = seen.terminals.first else {
            Issue.record("the ending was not a read fault: \(seen.terminals)")
            return
        }
        #expect(errno == EIO)
    }

    @Test func `a cutoff arriving behind an end of file never becomes the channel's ending`() {
        // The ONE terminal event, when two paths reach one. Both really do, in
        // every ordinary run: the read handler sees the end-of-file and cancels
        // itself, and the release path afterwards delivers the cutoff that says
        // cowork stopped listening. The first stands, because the alternative
        // converts a channel that genuinely finished into one cowork merely
        // walked away from — and only an end-of-file makes retained bytes a
        // complete suffix.
        //
        // Staged on `TerminalOnce` directly, and that is a statement about where
        // the rule is observable rather than a preference. The two paths cannot
        // be raced through a real pipe on demand, and downstream the ring's own
        // `finish` keeps the first ending too — so a build that delivered both
        // events is invisible from every surface above this one, right out to
        // the sealed page. This is the layer that decides it.
        let seen = Collected()
        let ending = TerminalOnce()

        ending.reached(.eof) { seen.record($0) }
        ending.reached(.cutoff(reason: "stopped_reading")) { seen.record($0) }

        let endedAtEOF: Bool = if case .eof? = seen.terminals.first { true } else { false }

        #expect(seen.terminals.count == 1, """
            a channel was handed \(seen.terminals.count) terminal events. A descriptor gets \
            exactly one, whichever path reaches one first: \(seen.terminals)
            """)
        #expect(endedAtEOF, """
            the ending that stood was \(String(describing: seen.terminals.first)) rather than the \
            end-of-file that was read first. A cutoff behind an eof claims cowork stopped \
            listening to a channel that had already finished, and the bytes it retained stop \
            being a complete suffix of what the worker said
            """)
    }
}

/// Collects what a stream listener was handed, keeping bytes and endings apart
/// so a test can assert on the SHAPE of the delivery and not only its content.
private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var received = Data()
    private var endings: [StreamEvent] = []

    var bytes: String { lock.withLock { String(decoding: received, as: UTF8.self) } }
    var terminals: [StreamEvent] { lock.withLock { endings } }

    func record(_ event: StreamEvent) {
        lock.withLock {
            if case let .bytes(data) = event { received.append(data) } else { endings.append(event) }
        }
    }
}

@testable import CoworkKit
import Foundation
import Testing

/// The capture seam: a handle is taken off the bytes ON THE WAY IN, so the
/// bound the ring keeps decides what a caller can READ and never what cowork
/// can RESUME.
///
/// Two facts, and they are separate. The ring stays exactly as bounded as it
/// was — the retained tail is still the last `capacity` bytes and the eviction
/// account is unchanged — and the handle survives anyway, because it was read
/// before the window moved.
@Suite
struct AHandleSurvivesTheRingItWasPrintedThroughTests {

    @Test func `keeps a handle the ring itself evicted`() {
        let ring = CaptureRing(capacity: 64, scanningFor: "thread_id")
        ring.append(Data("{\"type\":\"thread.started\",\"thread_id\":\"T-EVICTED\"}\n".utf8))
        for _ in 0..<40 {
            ring.append(Data("{\"type\":\"item.completed\"}\n".utf8))
        }

        let sealed = ring.freezeAndSnapshot()

        #expect(sealed.continuationHandle == "T-EVICTED",
                "the handle was read where the bytes were, not where the window ended up")
        #expect(!String(decoding: sealed.bytes, as: UTF8.self).contains("T-EVICTED"),
                """
                and the retained tail genuinely does NOT hold it any more — otherwise this \
                proves nothing the old transcript scan did not already do
                """)
        #expect(sealed.bytesEvicted > 0, "the ring stayed bounded")
    }

    @Test func `captures a handle for a dispatch whose capture is switched off`() {
        // Capacity zero is capture OFF — the same zero the record says out loud.
        // A ring that keeps no bytes still accepts every byte, so it still sees
        // the handle go past, and a dispatch that cannot afford a transcript is
        // not one that has to forfeit its conversation.
        let ring = CaptureRing(capacity: 0, scanningFor: "thread_id")
        ring.append(Data("{\"thread_id\":\"T-NO-RING\"}\n".utf8))

        let sealed = ring.freezeAndSnapshot()

        #expect(sealed.bytes.isEmpty)
        #expect(sealed.continuationHandle == "T-NO-RING")
    }

    @Test func `reads the final line a worker left unterminated`() {
        let ring = CaptureRing(capacity: 1024, scanningFor: "session_id")
        ring.append(Data("{\"session_id\":\"S-LAST\"}".utf8))

        #expect(ring.freezeAndSnapshot().continuationHandle == "S-LAST")
    }

    @Test func `a channel nobody reads a handle from claims none`() {
        // stderr, and every ring belonging to a row that declares no
        // continuation mechanism. `nil` is the honest answer: nothing looked.
        let ring = CaptureRing(capacity: 1024)
        ring.append(Data("{\"thread_id\":\"T-ON-STDERR\"}\n".utf8))

        #expect(ring.freezeAndSnapshot().continuationHandle == nil)
    }

    @Test func `reads the handle a redactor already replaced the secret in`() {
        // The scanner sits where the transcript does — AFTER the replacement —
        // so a handle can never be a route by which a resolved credential
        // reaches the record (ADR 006 clause 7).
        let secret = "a-resolved-credential-value"
        let ring = CaptureRing(capacity: 4096, scanningFor: "thread_id",
                               redacting: .resolved(secret))
        ring.append(Data("{\"thread_id\":\"\(secret)\"}\n".utf8))

        let sealed = ring.freezeAndSnapshot()

        #expect(sealed.continuationHandle?.contains(secret) != true,
                "a handle is not a hole in the redactor")
        #expect(sealed.redactions == 1)
    }
}

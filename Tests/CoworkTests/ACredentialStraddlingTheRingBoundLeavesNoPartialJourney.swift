//: @use-case:dispatch.redaction.a_credential_straddling_the_ring_bound_leaves_no_partial
import Foundation
import Testing

/// The journey for
/// `dispatch.redaction.a_credential_straddling_the_ring_bound_leaves_no_partial`.
///
/// **This row exists because the obvious fix site is not sufficient, and the
/// journey is the only thing that can say so.**
///
/// Redacting `CapturedSource.bytes` at `CaptureRing.freezeAndSnapshot` closes
/// the transcript, `record.json`, the sealed generation and both `output` views
/// in one place, and it is the natural place to put it. But the ring is a
/// BOUNDED window: a worker that writes more than `live_bytes_per_source` has
/// its oldest bytes overwritten while it runs, and the window's first byte can
/// land in the middle of a credential. By the time the freeze looks, the value's
/// head is gone, nothing matches, and the value's TAIL is sitting at the front of
/// the sealed bytes with nothing left to recognise it by.
///
/// ```
///   append(_:)  ─── the window moves here ────────► the head is already lost
///   freezeAndSnapshot()  ─── a redactor here sees a partial, not a value
/// ```
///
/// The only implementation that satisfies this replaces the value on the way IN
/// — as bytes reach the ring — holding back a tail window at least as long as
/// the pattern. Which is the same machinery
/// `dispatch.redaction.a_credential_split_across_live_flushes_never_lands_whole`
/// needs, so the two rows are not two costs: they are one mechanism, in the one
/// place that serves both doors out of the ring.
///
/// The ring is configured small so the edge is reachable in a few kilobytes.
/// `live_bytes_per_source` is a shipped configuration key, not a test seam, and
/// the edge is the same edge wherever it is put.
@Suite
struct ACredentialStraddlingTheRingBoundLeavesNoPartialJourney {
    private let stage: JourneyStage
    private static let ring = 4096

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a value whose head the ring overwrote leaves no tail in the sealed bytes`()
        throws
    {
        #expect(canaryIsAbsent)
        let secret = RedactedCredential.evicted
        let environment = try stage.creditedStation(
            "evicting", worker: RedactionWorker.straddlingTheRingBound(capacity: Self.ring),
            secret: secret, extraRows: stage.ringBoundedTo(Self.ring))

        let evidence = try redactionEvidence(
            backend: "evicting",
            task: "REDACTION-006: say more than the ring can hold", in: environment)
        let page = evidence.pages["stdout.bytes"] ?? ""
        let served = String(decoding: servedBytes(of: page) ?? Data(), as: UTF8.self)
        let sealed = String(decoding: evidence.sealed ?? Data(), as: UTF8.self)

        // The staging. All three, because any one alone is satisfied by a ring
        // that never evicted or by a worker that never ran.
        let evicted = Int(field("bytes-evicted", in: page) ?? "0") ?? 0
        #expect(evicted > 0, """
        the ring evicted nothing, so its window never moved and this journey did not stage \
        the boundary it exists for: \(page.prefix(400))
        """)
        #expect(served.contains("REDACTION-TAIL-MARKER"), """
        the retained window does not reach the end of what the worker wrote, so the ring \
        bound did not land where this row stages it: \(served.suffix(200))
        """)
        #expect(!served.contains("REDACTION-HEAD-MARKER"), """
        the whole of the worker's output survived the ring, so nothing was overwritten and \
        the boundary was never crossed.
        """)

        for (what, text) in [("the bytes the `output` page served", served),
                             ("the sealed generation on disk", sealed)] {
            let run = longestRun(of: secret, in: text)
            #expect(run == nil, """
            \(what) begins with \(run?.count ?? 0) bytes of the credential — the tail of a \
            value whose head the ring overwrote while the worker was still running. A \
            redactor at `freezeAndSnapshot` cannot see this: by then there is no value to \
            match, only its remains. The replacement has to happen as bytes reach the ring: \
            \(around(run ?? "", in: text))
            """)
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.a_credential_straddling_the_ring_bound_leaves_no_partial

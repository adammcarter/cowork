//: @use-case:dispatch.continuation.an_acknowledged_change_forfeits_the_witness_for_ever
import Foundation
import Testing

/// The journey for
/// `dispatch.continuation.an_acknowledged_change_forfeits_the_witness_for_ever`.
///
/// **Round 3's finding, and round 4's.** The sharpest pair in the review.
///
/// Round 3: the witness — *the handle that came back equals the one sent* — was
/// measured against ONE issuer's shape. A handle means nothing without the
/// thing that issued it; that is the first premise of the whole design. So when
/// a caller acknowledges `A → B` and `B` hands the same string back, that
/// equality was never shown to mean "B resumed A's conversation". It means B
/// returned a string.
///
/// ```
///   fingerprint unchanged   →  handle matches  →  continued
///   fingerprint ACKNOWLEDGED CHANGED
///                           →  handle matches  →  attempted,
///                                                 unwitnessed_after_
///                                                   acknowledged_backend_change
/// ```
///
/// The caller authorised an ATTEMPT, which is theirs to authorise. Nobody
/// authorised cowork to state something it had not established, and nobody
/// can — that is not a permission the caller holds.
///
/// Round 4: and the forfeit travels with the handle. Follow up on the CHILD,
/// with `B` unchanged, and the fingerprint matches and the generic rule applies
/// — so `B` would earn `continued` having never once been shown to mean
/// anything. Stability of an unproven issuer is not proof, so eligibility is
/// provenance carried on the handle rather than a property recomputed per
/// dispatch. A chain laundered once stays laundered.
@Suite
struct AnAcknowledgedChangeForfeitsTheWitnessForEverJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "a laundered chain stays laundered"
    /// The SAME handle throughout, on purpose. Every worker here echoes back
    /// whatever it is given, so handle equality holds at every generation — the
    /// forfeit is what has to stop `continued`, not a comparison failing.
    private var handle: String { "L-ECHOED-EVERYWHERE" }

    private func shape(_ which: String) throws -> [String: String] {
        let image = try stage.continuationExecutable(
            "laundering",
            ContinuationWorkers.echoing(handle,
                                        saying: followUpPayload("\(subject), shape \(which)")))
        return try stage.configured(stage.continuingBackend("agent", running: image))
    }

    /// `A` issues the handle; the caller acknowledges `A → B`; `B` runs and
    /// echoes the handle straight back. The child is the acknowledged dispatch.
    private func acknowledgedChild()
        throws -> (child: [String: Any], status: String, under: [String: String]) {
        let a = try shape("A")
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), under A"),
                                             backend: "agent", in: a)
        let b = try shape("B")
        let shown = try followedUp(first.id, task: followUpPayload("\(subject), across"), in: b)
        let seen = fingerprints(in: shown.reply.text)
        let child = try followedUp(
            first.id, task: followUpPayload("\(subject), approved"),
            acknowledging: acknowledgement(predecessor: first.id,
                                           from: seen.predecessor, to: seen.current),
            in: b)
        return (child.reply, child.status, b)
    }

    @Test func `forfeits continued on the acknowledged dispatch even when the handle matches`()
        throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let approved = try acknowledgedChild()

        #expect(!approved.child.isError,
                "the acknowledgement bought the launch: \(approved.child.text)")
        #expect(fact(Continuation.returned, in: approved.status) == Continuation.present,
                "and a handle came back at all: \(approved.status)")
        // The EQUALITY, read off B rather than off cowork's field. Every worker
        // here echoes back whatever handle it is given, so B's own transcript
        // naming `handle` is proof that the very handle went out and the very
        // handle came back — which is what makes this the interesting case
        // rather than an ordinary miss. Cowork says `present`, because a handle
        // is a capability and ADR 003 clause 8 says `status` never returns one.
        #expect(spokenOnStdout(approved.status).contains(handle),
                """
                B did not hand the very handle back, so the equality this case turns on never \
                held and the forfeit below would be indistinguishable from an ordinary failed \
                comparison: \(approved.status)
                """)
        #expect(fact(Continuation.verdict, in: approved.status) == Continuation.forfeited,
                """
                an acknowledgement permits a launch and cannot earn a witness. The word says \
                exactly which, so a later reader is not left to infer it: \(approved.status)
                """)
        #expect(fact(Continuation.verdict, in: approved.status) != Continuation.continued,
                """
                nobody authorised cowork to state something it had not established, and \
                nobody can — that is not a permission the caller holds: \(approved.status)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `marks the acknowledged dispatchs own handle unproven from birth`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let approved = try acknowledgedChild()

        #expect(fact(Continuation.provenance, in: approved.status) == Continuation.unproven,
                """
                the forfeit rides on the HANDLE rather than being recomputed per dispatch — \
                which is what makes it survive a fingerprint that then sits still: \
                \(approved.status)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses continued to the descendant of an acknowledged change under an unchanged backend`()
        throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let approved = try acknowledgedChild()

        // The laundering path, one generation on. B is UNCHANGED, so the
        // fingerprint matches exactly; the handle is echoed back, so equality
        // holds; and nothing about THIS call was acknowledged, so a per-dispatch
        // rule sees a clean, ordinary follow-up.
        let grandchild = try followedUp(identifier(approved.child),
                                        task: followUpPayload("\(subject), laundered"),
                                        in: approved.under)

        #expect(fact(Continuation.verdict, in: grandchild.status) != Continuation.continued,
                """
                round 4's laundering path: an unchanged fingerprint plus a matching handle \
                would hand `continued` to a shape that has never once been shown to mean \
                anything. Stability of an unproven issuer is not proof: \(grandchild.status)
                """)
        #expect(fact(Continuation.provenance, in: grandchild.status) == Continuation.unproven,
                """
                inherited by every descendant, never cleared by time and never cleared by a \
                fingerprint sitting still: \(grandchild.status)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `keeps the whole acknowledgement on the record so a later reader sees which change`()
        throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let approved = try acknowledgedChild()
        let seen = fingerprints(in: approved.status)

        #expect(!seen.predecessor.isEmpty && !seen.current.isEmpty,
                """
                which transition was approved, rather than merely that something was. A \
                record that said only "acknowledged" would leave the next reader unable to \
                tell what the caller actually looked at: \(approved.status)
                """)
        #expect(seen.predecessor != seen.current,
                "and the two ends of the approved move are kept apart: \(approved.status)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.an_acknowledged_change_forfeits_the_witness_for_ever

//: @use-case:dispatch.continuation.an_acknowledgement_names_one_transition_and_no_other
import Foundation
import Testing

/// The journey for
/// `dispatch.continuation.an_acknowledgement_names_one_transition_and_no_other`.
///
/// **Rounds 1 and 2, in one shape.** The override started life as a boolean,
/// and a boolean establishes only that somebody sent `true`. Round 1 found it
/// could be sent blind on the first call, before any refusal existed to look
/// at. Round 2 found that naming only the DESTINATION approves nothing: an
/// approval obtained for `A → B` still names `B` after the world has moved, and
/// can be replayed against an entirely different predecessor.
///
/// So it names the transition, and all three parts of it:
///
/// ```
///   acknowledge_changed_backend: {
///     predecessor              the dispatch id being continued
///     predecessor_fingerprint  what issued the handle
///     current_fingerprint      what would run now
///   }
///
///   at launch cowork re-derives BOTH and refuses again, with the NEW diff,
///   unless all three still match what was acknowledged.
/// ```
///
/// Cowork asks nobody — it is a server with no user. The refusal is the
/// question, the agent puts it to the person, and the acknowledgement is the
/// answer coming back. That only works if the refusal publishes both
/// fingerprints, so this suite pins that too: an override nobody can construct
/// is the same as no way through at all.
@Suite
struct AnAcknowledgementNamesOneTransitionJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "an acknowledgement names one transition"

    /// The same row, over the same path, with different bytes in the image.
    /// Everything else — name, arguments, resume contract, environment — is
    /// identical, so the only thing that can have moved is the fingerprint.
    private func shape(_ which: String) throws -> [String: String] {
        let image = try stage.continuationExecutable(
            "shifting",
            ContinuationWorkers.echoing("T-\(which)",
                                        saying: followUpPayload("\(subject), shape \(which)")))
        return try stage.configured(stage.continuingBackend("agent", running: image))
    }

    /// A predecessor under shape A, then the world moved to shape B, then the
    /// refusal that names the move.
    private func refusedAcrossTheChange()
        throws -> (predecessor: String, refusal: String, under: [String: String]) {
        let a = try shape("A")
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), under A"),
                                             backend: "agent", in: a)
        let b = try shape("B")
        let refused = try followedUp(first.id, task: followUpPayload("\(subject), across"),
                                     in: b)
        return (first.id, refused.reply.text, b)
    }

    @Test func `publishes both fingerprints so the acknowledgement can be constructed at all`()
        throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let across = try refusedAcrossTheChange()

        #expect(across.refusal.contains(FollowUpRefusal.backendChanged),
                "refused BY NAME, so an agent can branch without parsing English: \(across.refusal)")
        let seen = fingerprints(in: across.refusal)
        #expect(!seen.predecessor.isEmpty,
                """
                what issued the handle, published — an acknowledgement that cannot be \
                constructed from the refusal is no way through at all: \(across.refusal)
                """)
        #expect(!seen.current.isEmpty,
                "and what would run now: \(across.refusal)")
        #expect(seen.predecessor != seen.current,
                """
                the two really are different, or this journey staged no change and is \
                measuring nothing: \(across.refusal)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `admits the retry that names exactly the transition it was shown`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let across = try refusedAcrossTheChange()
        let seen = fingerprints(in: across.refusal)

        let retried = try followedUp(
            across.predecessor, task: followUpPayload("\(subject), approved"),
            acknowledging: acknowledgement(predecessor: across.predecessor,
                                           from: seen.predecessor, to: seen.current),
            in: across.under)

        #expect(!retried.reply.isError,
                """
                the caller looked, asked their user, and came back naming the exact change \
                they were shown. That is theirs to authorise and cowork launches it: \
                \(retried.reply.text)
                """)
        #expect(coworkStates(Continuation.pointer, in: retried.status),
                "and it is a real dispatch with real lineage: \(retried.status)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses an acknowledgement sent before any refusal produced it`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let across = try refusedAcrossTheChange()

        // Guessed, and it does not matter how plausibly: a caller who never saw
        // the diff has approved nothing, whatever they put in the fields.
        let guessed = try followedUp(
            across.predecessor, task: followUpPayload("\(subject), guessed"),
            acknowledging: acknowledgement(predecessor: across.predecessor,
                                           from: "cw-fingerprint-guessed-old",
                                           to: "cw-fingerprint-guessed-new"),
            in: across.under)

        #expect(guessed.reply.isError,
                """
                an acknowledgement cannot be sent ahead of the refusal that produced it — \
                otherwise the override is a boolean again, wearing a longer name: \
                \(guessed.reply.text)
                """)
        #expect(guessed.reply.text.contains(FollowUpRefusal.backendChanged),
                """
                and the refusal is the same one, carrying the REAL diff rather than the \
                caller's invention: \(guessed.reply.text)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses an approval replayed against a predecessor another shape issued`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")

        // Two predecessors, issued under two different shapes, and then a third
        // shape running now. This is round 2's hole exactly: with only the
        // destination named, an approval for `A → B` passes when replayed
        // against a dispatch that was issued under `C`, because the destination
        // is still `B`.
        let a = try shape("A")
        let underA = try dispatchedAndSettled(task: followUpPayload("\(subject), issued by A"),
                                              backend: "agent", in: a)
        let c = try shape("C")
        let underC = try dispatchedAndSettled(task: followUpPayload("\(subject), issued by C"),
                                              backend: "agent", in: c)
        let b = try shape("B")

        let shown = try followedUp(underA.id, task: followUpPayload("\(subject), for A"), in: b)
        let approved = fingerprints(in: shown.reply.text)

        let replayed = try followedUp(
            underC.id, task: followUpPayload("\(subject), replayed onto C"),
            acknowledging: acknowledgement(predecessor: underA.id,
                                           from: approved.predecessor, to: approved.current),
            in: b)

        #expect(replayed.reply.isError,
                """
                binding the PREDECESSOR and its fingerprint makes an acknowledgement mean the \
                one transition it was shown. This one names a dispatch that is not the one \
                being continued: \(replayed.reply.text)
                """)
        #expect(replayed.reply.text.contains(FollowUpRefusal.backendChanged),
                "refused again, with C's own diff: \(replayed.reply.text)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses a stale approval once the world moves on again`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")

        let a = try shape("A")
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), under A"),
                                             backend: "agent", in: a)
        let b = try shape("B")
        let shown = try followedUp(first.id, task: followUpPayload("\(subject), for B"), in: b)
        let approved = fingerprints(in: shown.reply.text)

        // The world moves AGAIN, between the refusal and the retry.
        let c = try shape("C")
        let stale = try followedUp(
            first.id, task: followUpPayload("\(subject), stale"),
            acknowledging: acknowledgement(predecessor: first.id,
                                           from: approved.predecessor, to: approved.current),
            in: c)

        #expect(stale.reply.isError,
                """
                cowork re-derives BOTH fingerprints at launch and refuses again unless all \
                three still match. An approval for `A → B` authorises nothing once `C` is \
                what would run: \(stale.reply.text)
                """)
        let now = fingerprints(in: stale.reply.text)
        #expect(now.current != approved.current,
                """
                and the second refusal carries the NEW diff, so the caller can ask their user \
                about the change that is actually in front of them: \(stale.reply.text)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.an_acknowledgement_names_one_transition_and_no_other

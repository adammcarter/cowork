//: @use-case:dispatch.continuation.a_handle_is_private_state_and_status_serves_only_its_presence
import Foundation
import Testing

/// The journey for
/// `dispatch.continuation.a_handle_is_private_state_and_status_serves_only_its_presence`.
///
/// **A continuation handle is a CAPABILITY, not a fact about a dispatch.**
/// Anyone holding the bytes can resume that conversation against the user's own
/// agent — so two ADRs say the same thing in the same words. ADR 003 clause 8:
/// continuation handles "are stored in protected dispatch data, never returned
/// by `status` or `output`". ADR 016 clause 2, on the `output` row: "Private
/// continuation handles are never returned."
///
/// Cowork serves them today. Three lines of `status` carry the bytes, and the
/// only thing standing between them and a reader is that they are folded onto
/// one line. Folding stops a handle forging a FIELD; it hands the capability
/// over exactly as before.
///
/// ```
///   what a caller acts on          what it needs
///   ─────────────────────          ─────────────
///   a handle was sent              THAT one was          → present
///   something came back            THAT one did          → present
///   the same one came back         the VERDICT already   → continuation: continued
///   a different one came back      says which            → continuation: unwitnessed
///   nothing came back              THAT one did not      → absent
///   the bytes themselves           nothing a caller does
/// ```
///
/// Every distinction survives on the two words plus the verdict beside them, and
/// the capability stops being served to anyone who can call `status`. Nothing in
/// the product consumed those lines and no caller ever needed them: `follow_up`
/// takes an `id` and no handle, because cowork reads the handle out of the
/// record's own protected evidence itself.
///
/// **What this journey claims, exactly, and what it deliberately does not.**
/// It governs COWORK'S OWN CONTROL REGION — everything above the first
/// `--- stdout ---` banner, which is the part a caller parses by key and the
/// part cowork is answerable for. It does NOT claim the response is free of the
/// handle: a worker that printed its handle on its own stdout has its transcript
/// echoed back, and taking bytes out of a transcript needs the output redactor
/// of ADR 006 clause 7, which is not built. That is a different seam and a
/// separately recorded gap, and it is named here so no later reader mistakes
/// these assertions for a proof the whole response is handle-free.
///
/// **The third arm is not optional.** "The bytes are gone" is satisfied by a
/// build that simply LOST the handle, which would fix the disclosure by breaking
/// continuation altogether. So every arm that removes something proves, beside
/// it, that cowork still holds what it stopped serving — by following up and
/// reading the exact bytes off the argv the successor was launched with, which
/// is the one layer where a handle is legitimately allowed to exist.
@Suite
struct AHandleIsPrivateStateAndStatusServesItsPresenceJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "a handle is private state"

    /// Conspicuously fake and unmistakably this journey's, so a failure message
    /// that quotes it cannot be read as a real session having leaked, and a
    /// substring search for it cannot match anything else in a rendering.
    private var handle: String { "P-FAKE-HANDLE-NEVER-SERVED" }
    private var substituted: String { "P-FAKE-HANDLE-STARTED-OVER" }

    private func world(_ name: String, _ body: String) throws -> [String: String] {
        try stage.configured(stage.continuingBackend(
            name, running: try stage.continuationExecutable(name, body),
            arguments: ["run", "{task}"]))
    }

    /// Cowork's own lines, as one string, with the worker's transcript cut off.
    ///
    /// Every assertion about disclosure below reads this rather than the whole
    /// reply, and reads the REGION rather than one key: a build that moved the
    /// bytes from `continuation-handle:` to some other line of its own would
    /// satisfy every per-key assertion there is and disclose exactly as much.
    private func coworksOwnLines(of status: String) -> String {
        String(spokenByCowork(status))
    }

    @Test func `never writes the handle it issued into anything cowork itself said`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world("issuing", ContinuationWorkers.echoing(
            handle, saying: followUpPayload(subject)))
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), issues one"),
                                             backend: "issuing", in: environment)

        #expect(spokenOnStdout(first.status).contains(handle),
                """
                the fixture landed: the worker really did issue this handle in its completion \
                object, so what follows is about a handle that exists rather than about one no \
                run ever produced: \(first.status)
                """)
        #expect(!coworksOwnLines(of: first.status).contains(handle),
                """
                COWORK wrote the handle down in its own control region. A handle is a \
                capability — whoever holds these bytes can resume this conversation against \
                the user's own agent — and ADR 003 clause 8 and ADR 016 clause 2 both say it \
                is never returned by `status`. Asserted over the whole region rather than one \
                key, because moving the bytes to a different line discloses the same \
                capability: \(coworksOwnLines(of: first.status))
                """)
        #expect(fact(Continuation.issued, in: first.status) == Continuation.present,
                """
                and the fact a successor actually needs is still stated: this dispatch left a \
                handle behind. `present`, not the bytes — a caller decides whether a follow-up \
                is possible, and never resumes by hand: \(first.status)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `still holds the handle it stopped serving and sends it back itself`() throws {
        // WITHOUT THIS ARM THE ONE ABOVE IS SATISFIED BY A BUILD THAT LOST THE
        // HANDLE. Cowork reads the handle out of the record's own evidence and
        // hands it to the successor's argv; the caller neither supplies it nor
        // sees it. That is the whole reason the field can stop carrying bytes.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let argv = stage.path("resumed-argv")
        let environment = try world("holding", ContinuationWorkers.recordingItsArgv(
            to: argv, issuing: handle, saying: followUpPayload(subject)))
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), first turn"),
                                             backend: "holding", in: environment)
        // Only the follow-up's launch is the subject; the predecessor's argv
        // went to the same file and would otherwise be read as part of it.
        try FileManager.default.removeItem(atPath: argv)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), second turn"),
                                  in: environment)

        #expect(!next.reply.isError, "the follow-up was admitted: \(next.reply.text)")
        let handed = argvHanded(to: argv)
        #expect(handleFollowedTheResumeFlag(handle, in: handed),
                """
                the successor was launched WITHOUT the predecessor's handle. Cowork stopped \
                serving the bytes and stopped holding them, which fixes the disclosure by \
                destroying the feature — a caller has no way to supply a handle, because \
                `follow_up` takes an id and no handle at all: \(handed)
                """)
        #expect(fact(Continuation.sent, in: next.status) == Continuation.present,
                """
                and the record says a handle WAS sent, without saying which: the caller does \
                nothing with the bytes, and cowork already knows them: \(next.status)
                """)
        #expect(fact(Continuation.returned, in: next.status) == Continuation.present,
                "something came back from the worker: \(next.status)")
        #expect(fact(Continuation.verdict, in: next.status) == Continuation.continued,
                """
                and the VERDICT is what says the thing that came back was the thing that went \
                out. `present` plus `continued` carries every distinction the two byte fields \
                carried, and hands nobody a capability: \(next.status)
                """)
        #expect(!coworksOwnLines(of: next.status).contains(handle),
                """
                the follow-up's own control region names the handle. It is the same capability \
                on a second record, and a chain of continuations would publish it once per \
                turn: \(coworksOwnLines(of: next.status))
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `says a handle came back and that none did, and neither says which`() throws {
        // The two absences that are not each other, on one run each. `absent`
        // is a fact a caller branches on — there is nothing to continue — and a
        // build that emitted it for every dispatch would say it about runs that
        // have no continuation mechanism at all, which the control arm below
        // catches.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try stage.configured(stage.continuingBackend(
            "losing",
            running: try stage.continuationExecutable(
                "losing",
                ContinuationWorkers.losingTheHandle(handle, saying: followUpPayload(subject))),
            arguments: ["run", "{task}"])
            + stage.backend("plain", running: try stage.script(
                "plain", "printf '%s\\n' '\(followUpPayload("\(subject), no continuation"))'")))

        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), issues one"),
                                             backend: "losing", in: environment)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), loses it"),
                                  in: environment)
        let unrelated = try dispatchedAndSettled(
            task: followUpPayload("\(subject), never continues"), backend: "plain",
            in: environment)

        #expect(fact("state", in: next.status) == "succeeded",
                "the WORK succeeded — exit zero, an ordinary answer: \(next.status)")
        #expect(fact(Continuation.returned, in: next.status) == Continuation.absent,
                """
                nothing came back, said as nothing rather than left out — "a different handle \
                came back" and "no handle came back at all" are different facts and a caller \
                acts differently on them: \(next.status)
                """)
        #expect(!coworkStates(Continuation.issued, in: next.status),
                """
                and a run that issued nothing states no issued key at all, so the ABSENCE of \
                the line is the answer rather than a word claiming one exists: \(next.status)
                """)
        #expect(!coworkStates(Continuation.returned, in: unrelated.status)
                    && !coworkStates(Continuation.sent, in: unrelated.status)
                    && !coworkStates(Continuation.issued, in: unrelated.status),
                """
                THE CONTROL. A dispatch against a row that declares no continuation mechanism \
                says nothing about handles at all. Without this, a build that answered \
                `absent` to every key on every dispatch would satisfy the arm above while \
                telling a caller that runs which can never continue have failed to: \
                \(unrelated.status)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `keeps the substituted handle a worker returned without publishing it`() throws {
        // The nastiest disclosure of the three, because the bytes are not even
        // the caller's own conversation: a worker that quietly started over
        // hands back a handle to a BRAND NEW session, and cowork published it
        // under `continuation-handle-returned:`. The caller still has to be able
        // to carry on from where the worker actually is — so the substituted
        // handle is kept, and proved kept by the launch that uses it.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let argv = stage.path("substituted-argv")
        let environment = try world("startingover",
                                    ContinuationWorkers.startingOverAndRecordingItsArgv(
                                        to: argv, handle, thenIssuing: substituted,
                                        saying: followUpPayload(subject)))
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), first turn"),
                                             backend: "startingover", in: environment)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), starts over"),
                                  in: environment)
        try FileManager.default.removeItem(atPath: argv)
        let third = try followedUp(identifier(next.reply),
                                   task: followUpPayload("\(subject), carries on"),
                                   in: environment)

        #expect(fact(Continuation.verdict, in: next.status) == Continuation.unwitnessed,
                """
                a different handle came back, so there is no witness — the case the whole \
                comparison exists for: \(next.status)
                """)
        #expect(fact(Continuation.returned, in: next.status) == Continuation.present,
                """
                and something DID come back, said without saying what. `present` beside \
                `unwitnessed` is exactly "a handle arrived and it was not ours", which is what \
                the bytes were being published to convey: \(next.status)
                """)
        #expect(!coworksOwnLines(of: next.status).contains(substituted),
                """
                cowork published the handle of a session the caller never asked for. It is a \
                capability against a fresh conversation, and it was being handed to whoever \
                called `status`: \(coworksOwnLines(of: next.status))
                """)
        #expect(!third.reply.isError,
                "the chain carries on from where the worker actually is: \(third.reply.text)")
        #expect(handleFollowedTheResumeFlag(substituted, in: argvHanded(to: argv)),
                """
                the substituted handle was DISCARDED rather than kept. A caller that is told \
                only `unwitnessed` cannot recover it — the bytes are no longer served — so \
                cowork keeping them is the whole of what makes the next turn possible: \
                \(argvHanded(to: argv))
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.a_handle_is_private_state_and_status_serves_only_its_presence

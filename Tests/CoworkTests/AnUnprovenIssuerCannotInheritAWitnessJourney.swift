//: @use-case:dispatch.continuation.a_handle_from_an_unmeasured_issuer_can_never_be_witnessed
import Foundation
import Testing

/// The journey for
/// `dispatch.continuation.a_handle_from_an_unmeasured_issuer_can_never_be_witnessed`.
///
/// **Round 5's finding, and the first test the reviewer named.** Round 4 closed
/// the laundering path for chains that cross an ACKNOWLEDGED change, by carrying
/// a permanent ineligibility bit on the descendants. But that bit encoded only
/// the absence of a known disqualifier. It never encoded the positive fact the
/// verdict needs — that this exact issuer was ever SHOWN to mean anything by
/// returning a handle.
///
/// So the attack needs no acknowledgement at all:
///
/// ```
///   A is the shape somebody measured
///        │
///        ▼  the executable is rewritten in place: a NEW fingerprint, B,
///           which nobody has measured and nobody acknowledged either
///   an ORDINARY fresh dispatch under B  →  handle K
///        │
///        ▼  follow up on THAT, with B unchanged, and B hands K straight back
///   fingerprint matches · handle matches · no acknowledgement was ever crossed
///        │
///        ▼
///   a build that reads "untainted" as "witnessable" writes `continued` here,
///   for a shape nobody ever established returns its handle for any reason
///   other than that it was asked to.
/// ```
///
/// The suite asserts the negative because the negative is the whole finding:
/// equality held, the fingerprint matched exactly, nothing was acknowledged,
/// and `continued` must still be unconstructable. `unproven` is a more
/// conservative answer after every upgrade, and it is the true one.
///
/// It drives the real binary over two sessions because the executable changes
/// BETWEEN them, and a configuration snapshot is read once per server — a unit
/// test could not see a fingerprint taken from a file that has since been
/// rewritten.
@Suite
struct AnUnprovenIssuerCannotInheritAWitnessJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "an unmeasured issuer inherits nothing"
    private var handleK: String { "K-UNMEASURED-B" }

    /// The row, twice over one path. `measured` and `unmeasured` differ only in
    /// the bytes of the executable, which is precisely what the content digest
    /// exists to notice: the path, the row name, the arguments, the resume
    /// contract and the environment are identical throughout.
    private func worldWhere(theExecutableSays what: String) throws -> [String: String] {
        let image = try stage.continuationExecutable(
            "unmeasured", ContinuationWorkers.echoing(handleK, saying: followUpPayload(what)))
        return try stage.configured(stage.continuingBackend("issuer", running: image))
    }

    @Test func `starts a fresh handle unproven when its issuer was never measured`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")

        // A: the shape a measurement was taken against.
        let measured = try worldWhere(theExecutableSays: "\(subject) — shape A")
        _ = try dispatchedAndSettled(task: followUpPayload("\(subject), under A"),
                                     backend: "issuer", in: measured)

        // B: the same path, different bytes. Nobody measured this one, and
        // nobody acknowledged anything either — this is an ordinary upgrade.
        let unmeasured = try worldWhere(theExecutableSays: "\(subject) — shape B")
        let fresh = try dispatchedAndSettled(task: followUpPayload("\(subject), fresh under B"),
                                             backend: "issuer", in: unmeasured)

        #expect(fact(Continuation.issued, in: fresh.status) == handleK,
                """
                the fresh dispatch under B really did issue a handle, or the rest of \
                this journey is measuring nothing: \(fresh.status)
                """)
        #expect(fact(Continuation.provenance, in: fresh.status) == Continuation.unproven,
                """
                round 5: a handle born under a fingerprint nobody measured is UNPROVEN. \
                Not "untainted" — nothing bad happened to it, and nothing good was ever \
                established about it either: \(fresh.status)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `refuses continued when an unproven issuer hands back the very handle it was sent`()
        throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")

        let measured = try worldWhere(theExecutableSays: "\(subject) — shape A")
        _ = try dispatchedAndSettled(task: followUpPayload("\(subject), under A"),
                                     backend: "issuer", in: measured)

        let unmeasured = try worldWhere(theExecutableSays: "\(subject) — shape B")
        let fresh = try dispatchedAndSettled(task: followUpPayload("\(subject), fresh under B"),
                                             backend: "issuer", in: unmeasured)

        // B is UNCHANGED across this call. The fingerprint matches exactly,
        // there is nothing to acknowledge, and the worker echoes back the
        // handle it is given — the strongest position the generic rule can be
        // put in, and it still may not write `continued`.
        let followUp = try followedUp(fresh.id,
                                      task: followUpPayload("\(subject), continue under B"),
                                      in: unmeasured)

        #expect(!followUp.reply.isError,
                """
                nothing here is refusable: the backend is visible, the predecessor is \
                terminal, it left a handle, and the fingerprint is byte-for-byte the one \
                that issued it. \(followUp.reply.text)
                """)
        #expect(fact(Continuation.returned, in: followUp.status) == handleK,
                """
                the equality really did hold — this journey proves `continued` is refused \
                DESPITE it, not because the handle came back different: \(followUp.status)
                """)
        #expect(fact(Continuation.verdict, in: followUp.status) == Continuation.unwitnessed,
                """
                stability of an unproven issuer is not proof. B returned a string; that it \
                is the same string was never shown to mean B resumed anything: \
                \(followUp.status)
                """)
        #expect(fact(Continuation.verdict, in: followUp.status) != Continuation.continued,
                """
                the laundering path round 5 found, closed: an ordinary fresh dispatch under \
                an unmeasured fingerprint crosses no acknowledgement, so "untainted" would \
                let it claim a witness it never earned: \(followUp.status)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `carries the unproven provenance on to every descendant of the chain`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")

        let unmeasured = try worldWhere(theExecutableSays: "\(subject) — shape B")
        let fresh = try dispatchedAndSettled(task: followUpPayload("\(subject), fresh under B"),
                                             backend: "issuer", in: unmeasured)
        let child = try followedUp(fresh.id, task: followUpPayload("\(subject), child"),
                                   in: unmeasured)
        let childID = child.reply.text
        let grandchild = try followedUp(childID,
                                        task: followUpPayload("\(subject), grandchild"),
                                        in: unmeasured)

        #expect(fact(Continuation.provenance, in: child.status) == Continuation.unproven,
                """
                eligibility is carried WITH the handle and inherited, never recomputed \
                per dispatch from a fingerprint sitting still: \(child.status)
                """)
        #expect(fact(Continuation.verdict, in: grandchild.status) == Continuation.unwitnessed,
                """
                a chain that never began in proof never starts claiming it, however many \
                generations of an unchanged fingerprint it survives: \(grandchild.status)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.a_handle_from_an_unmeasured_issuer_can_never_be_witnessed

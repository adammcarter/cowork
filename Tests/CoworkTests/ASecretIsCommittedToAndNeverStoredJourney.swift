//: @use-case:dispatch.continuation.a_credential_is_committed_to_and_never_stored
import Foundation
import Testing

/// The journey for `dispatch.continuation.a_credential_is_committed_to_and_never_stored`.
///
/// **Round 1's finding 2, and the constraint it had to be solved under.** ADR
/// 003 clause 6 keeps resolved secret bytes out of the fingerprint, and rightly
/// — a record is not a place a secret lives. But comparing only the POINTER
/// misses the change the design itself calls material: one account's key at the
/// first dispatch and another's at the follow-up is a different account under an
/// unchanged name, and cowork would have said "no change".
///
/// So: a keyed digest of the resolved value, under a key cowork mints per
/// records root and keeps out of the record.
///
/// ```
///   equality is decidable          a rotated value reads as the change it is
///   the secret is not recoverable  from anything that was stored
///   the caller is ASKED            rather than surprised
/// ```
///
/// Both halves are pinned here, and the second is the one that needs a real
/// process and a real store: a journey that read only the rendering would miss
/// a value written into `record.json`, and a unit test would miss both.
///
/// **The scope, stated rather than assumed.** Endpoints are out of this bite by
/// name. What a CLI row carries IN THE CONFIGURATION is its `[cli.<name>.env]`
/// table, and a value declared there is what this suite commits to and proves is
/// never stored.
///
/// **Why the entry is not called `FOLLOW_UP_KEY` any more.** It was, and the
/// name is now refused at load: a `[cli.*.env]` key whose name says it carries a
/// secret cannot be written into a configuration file at all
/// (`environmentCarriesASecret`, pinned by
/// `ASecretWrittenIntoARowsEnvironmentIsRefusedTests`). The claim this suite
/// makes never rested on the name — the VALUE is the conspicuous secret, and it
/// is the value that must reach the child, move the commitment when it rotates,
/// and appear in no record. A row that points at its secret with `credential`
/// instead is a different case and correctly not this one: the value then lives
/// outside the configuration, so rotating it is not a change to the row.
@Suite
struct ASecretIsCommittedToAndNeverStoredJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "a credential is committed to, never copied"
    private var handle: String { "S-ISSUED-UNDER-ONE-ACCOUNT" }
    /// Conspicuous and inert. Nothing reads it; it exists to be searched for in
    /// every place it must not be.
    private func secret(_ which: String) -> String {
        "sk-follow-up-journey-\(which)-must-never-be-stored"
    }

    private var recordsRoot: String { stage.path("dispatches") }

    private func world(holding value: String) throws -> [String: String] {
        let image = try stage.continuationExecutable(
            "credentialled",
            ContinuationWorkers.reportingAnEntry("FOLLOW_UP_ENTRY", issuing: handle,
                                                 saying: followUpPayload(subject)))
        return try stage.configured(stage.continuingBackend(
            "agent", running: image, environment: ["FOLLOW_UP_ENTRY": value]))
    }

    @Test func `keeps the resolved value out of the record it commits to`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let value = secret("first")
        let environment = try world(holding: value)
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), under one account"),
                                             backend: "agent", in: environment)

        #expect(first.status.contains("entry-length: \(value.utf8.count)"),
                """
                the value really did reach the child, or this journey proves only that an \
                absent thing is absent: \(first.status)
                """)
        #expect(fact(Continuation.issued, in: first.status) == Continuation.present,
                """
                and the dispatch recorded a handle, so there IS a fingerprint beside it to \
                have committed the credential into. Presence is exactly what this arm needs — \
                the question here is whether continuation evidence exists at all, and the \
                handle's own bytes are private state (ADR 003 clause 8): \(first.status)
                """)
        #expect(!first.status.contains(value),
                "a status is one of the sinks a secret may not enter: \(first.status)")
        #expect(!everythingUnder(recordsRoot).contains(value),
                """
                and neither is the store. Equality has to be DECIDABLE without the bytes \
                being recoverable from anything that was written down — a keyed digest, \
                under a key cowork keeps out of the record
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `reads a rotated value under an unchanged name as the change it is`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let first = try dispatchedAndSettled(
            task: followUpPayload("\(subject), before rotation"), backend: "agent",
            in: try world(holding: secret("first")))

        // The NAME is identical and the row is otherwise untouched. Only the
        // resolved value moved — which is a different account wearing the same
        // pointer, and the case a pointer comparison cannot see.
        let rotated = try world(holding: secret("second"))
        let refused = try followedUp(first.id, task: followUpPayload("\(subject), after rotation"),
                                     in: rotated)

        #expect(refused.reply.isError,
                """
                a rotated credential under an unchanged pointer is a change cowork must \
                surface, not one it decides is harmless: \(refused.reply.text)
                """)
        #expect(refused.reply.text.contains(FollowUpRefusal.backendChanged),
                "and it is the same named refusal: \(refused.reply.text)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `names the commitment in the diff without printing either value`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let before = secret("first"), after = secret("second")
        let first = try dispatchedAndSettled(
            task: followUpPayload("\(subject), before rotation"), backend: "agent",
            in: try world(holding: before))
        let refused = try followedUp(first.id, task: followUpPayload("\(subject), after"),
                                     in: try world(holding: after))

        #expect(!refused.reply.text.contains(before) && !refused.reply.text.contains(after),
                """
                diagnostics are one of the sinks a secret may not enter (ADR 006 clause 4). A \
                refusal that helpfully showed the caller both keys would have leaked two: \
                \(refused.reply.text)
                """)
        #expect(refused.reply.text.contains("FOLLOW_UP_ENTRY"),
                """
                the caller still learns WHICH entry moved, because that is the question they \
                have to put to their user — the name is not the secret: \(refused.reply.text)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.a_credential_is_committed_to_and_never_stored

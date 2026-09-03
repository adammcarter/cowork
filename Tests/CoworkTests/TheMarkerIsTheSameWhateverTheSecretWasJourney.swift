//: @use-case:dispatch.redaction.the_marker_is_the_same_whatever_the_secret_was
import Foundation
import Testing

/// The journey for `dispatch.redaction.the_marker_is_the_same_whatever_the_secret_was`.
///
/// Clause 7's last sentence: cowork "never logs the value in order to prove
/// redaction". A marker reading `[redacted: sk-red…]`, or an accounting line
/// carrying a prefix, or a marker padded to the length of what it replaced —
/// each of them satisfies "the value is absent" and discloses part of the value
/// anyway. The first is a leak; the last is an oracle, and a worker that can
/// choose what it prints can measure a credential's length through it.
///
/// **The observable that separates a marker carrying nothing from one carrying a
/// little is INVARIANCE.** Two dispatches, two stations, the same worker text
/// byte for byte, and two credentials that share no bytes and are seventeen
/// bytes apart in length. If the marker embeds any part of the value, or varies
/// its own length with the value's, the two retained transcripts differ. If it
/// embeds nothing, they are identical.
///
/// That is a stronger rule than clause 7 states on its face, and it is RED's
/// judgement: it is the only property a journey can actually measure, and
/// anything weaker is a test that inspects the marker's spelling rather than
/// what the marker discloses.
@Suite
struct TheMarkerIsTheSameWhateverTheSecretWasJourney {
    @Test func `two different credentials leave two identical transcripts`() throws {
        #expect(canaryIsAbsent)
        let first = RedactedCredential.cli
        let second = RedactedCredential.second
        #expect(first.count != second.count,
                "the two sentinels must differ in LENGTH or this row measures nothing")

        let spoken = try [first, second].map { secret -> String in
            // A station each, so nothing but the credential differs — and the
            // worker script is the same text in both, written by the same
            // builder from the same constants.
            let stage = try JourneyStage()
            let environment = try stage.creditedStation(
                "invariant", worker: RedactionWorker.echoing(on: "stdout"), secret: secret)
            let replies = try converse([
                { _ in .initialize },
                { _ in .initialized },
                { _ in .call(id: 2, "dispatch_start",
                             ["intent": "a journey dispatch", "task": "REDACTION-006: say back what you were given",
                              "backend": "invariant", "workspace": NSNull()]) },
                { replies in .call(id: 3, "dispatch_wait", ["id": minted(replies, at: 2),
                                                   "timeout_seconds": 30]) },
            ], environment: environment)
            return spokenOnStdout(replies[3]?.text ?? "")
        }

        for (index, text) in spoken.enumerated() {
            #expect(text.contains(RedactedCredential.head)
                    && text.contains(RedactedCredential.tail), """
            dispatch \(index + 1) retained no worker bytes, so two empty transcripts would \
            compare equal and prove nothing: \(text.prefix(400))
            """)
        }
        #expect(longestRun(of: first, in: spoken[0]) == nil
                && longestRun(of: second, in: spoken[1]) == nil, """
        neither credential was redacted at all, so the comparison below is a comparison of \
        two leaks: `\(spoken[0])` against `\(spoken[1])`.
        """)
        #expect(spoken[0] == spoken[1], """
        two dispatches that differ ONLY in which credential cowork resolved left two \
        different transcripts:

          \(spoken[0])
          \(spoken[1])

        The difference is what the marker is carrying about the value it replaced — its \
        bytes, its head, or its length. Clause 7 forbids logging the value in order to \
        prove redaction, and a marker whose shape follows the secret is a measurement of \
        the secret that any worker can take.
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.the_marker_is_the_same_whatever_the_secret_was

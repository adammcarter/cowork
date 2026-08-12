//: @use-case:dispatch.redaction.a_lookalike_cowork_never_resolved_passes_through_untouched
import Foundation
import Testing

/// The journey for
/// `dispatch.redaction.a_lookalike_cowork_never_resolved_passes_through_untouched`.
///
/// **This is not a secret scanner and must never become one.** ADR 006 clause 8
/// says so in the ADR's own voice: cowork does not claim to recognise an
/// unrelated repository secret, an encoded or transformed credential, or secret
/// material a same-UID CLI read for itself. The promise is narrow and exact —
/// the values cowork itself resolved are not echoed back — and a build that
/// widened it would be making a promise it cannot keep while quietly destroying
/// worker output that merely resembles a key.
///
/// The failure this row exists to catch is a real one: a heuristic added
/// alongside the exact-match redactor "for safety" turns every `sk-`, every long
/// hex run, every `Bearer …` in a worker's own logs into a hole, and the person
/// reading that transcript is trying to debug the very thing that was removed.
///
/// One worker emits BOTH values in one line, so this row cannot pass by
/// redacting nothing and cannot pass by redacting everything.
@Suite
struct ALookalikeCoworkNeverResolvedPassesThroughJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a string that merely looks like a key comes back byte for byte`() throws {
        #expect(canaryIsAbsent)
        let resolved = RedactedCredential.cli
        let lookalike = RedactedCredential.lookalike
        let environment = try stage.creditedStation(
            "both", worker: RedactionWorker.echoingBesideALookalike(), secret: resolved)

        let evidence = try redactionEvidence(
            backend: "both", task: "REDACTION-006: say two things that look alike",
            in: environment)

        // What cowork never resolved travels untouched, at every boundary that
        // carries the worker's bytes as plain text. Named one by one rather
        // than filtered, because "the surfaces this worker wrote to" is a fact
        // about the fixture and a filter would quietly shrink to nothing.
        let carrying: [(String, String)] = [
            ("the `wait` rendering", spokenOnStdout(evidence.waited)),
            ("the `status` rendering", spokenOnStdout(evidence.reported)),
            ("the `output` page in view text",
             servedText(of: evidence.pages["stdout.text"] ?? "")),
            ("the bytes the `output` page served in view bytes",
             String(decoding: servedBytes(of: evidence.pages["stdout.bytes"] ?? "") ?? Data(),
                    as: UTF8.self)),
            ("record.json on disk", evidence.recordJSON),
            ("the sealed generation on disk",
             String(decoding: evidence.sealed ?? Data(), as: UTF8.self)),
        ]
        for (what, text) in carrying {
            #expect(text.contains(lookalike), """
            \(what) does not carry the look-alike whole. Cowork never resolved this value: \
            it is a worker's own bytes, and altering them is a claim about somebody else's \
            secrets that clause 8 says cowork does not make. Expected \
            `\(lookalike)`, found: \(text.prefix(500))
            """)
        }

        // And the value it DID resolve is gone — without which the line above is
        // satisfied by a build that redacts nothing at all.
        for (what, text) in evidence.everyRendering {
            let run = longestRun(of: resolved, in: text)
            #expect(run == nil, """
            \(what) carries \(run?.count ?? 0) bytes of the credential cowork DID resolve, \
            so the pass-through above proves only that this build redacts nothing: \
            \(around(run ?? "", in: text))
            """)
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.a_lookalike_cowork_never_resolved_passes_through_untouched

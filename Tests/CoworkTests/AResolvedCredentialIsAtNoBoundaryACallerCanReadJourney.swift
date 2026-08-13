//: @use-case:dispatch.redaction.a_resolved_credential_is_at_no_boundary_a_caller_can_read
//: @use-case:dispatch.providers.a_resolved_secret_stays_out_of_everything_that_is_shown
import Foundation
import Testing

/// The journey for
/// `dispatch.redaction.a_resolved_credential_is_at_no_boundary_a_caller_can_read`.
///
/// ADR 006 clause 7: before cowork persists a record, a diagnostic or a retained
/// transcript entry, it replaces an exact occurrence of a credential value IT
/// RESOLVED. Measured on this build on 2026-08-12, against the real binary, it
/// replaces nothing: a `[cli.*]` row declaring `credential`/`credential_env`
/// serves the resolved value straight back through
///
/// ```
///   status / wait / cancel      the retained transcript, both channels
///   output   view: text         the `--- text ---` block
///   output   view: bytes        inside the base64 `content:` field
///   record.json                 output.standardOutput.text, on disk
///   output/g_*                  the sealed generation, on disk
/// ```
///
/// One row and one journey for all six, parameterised over the channel, because
/// they are one mechanism seen from six places: every one of them is downstream
/// of `CaptureRing.freezeAndSnapshot`, and a build that redacts there closes all
/// six at once. Six rows would buy one claim six times and would let a caller
/// believe six independent things had been proved.
///
/// **The channel is a parameter and not a second row.** `stdout` and `stderr`
/// are the same `CapturedSource` type frozen twice; a build that treated them
/// differently would be a build that redacted one branch of a two-branch
/// expression, and the arm catches that without pretending it is new behaviour.
///
/// **The markers are the anti-vacuity guard.** Every assertion below is an
/// ABSENCE, and absence is what a build that dropped the transcript, refused the
/// dispatch, or served an empty page produces perfectly. So the surrounding
/// bytes must still be there, in the channel the worker used, at every boundary.
@Suite
struct AResolvedCredentialIsAtNoBoundaryACallerCanReadJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test(arguments: ["stdout", "stderr"])
    func `a credential cowork resolved reaches no boundary a caller reads`(
        _ channel: String
    ) throws {
        #expect(canaryIsAbsent)
        let secret = RedactedCredential.cli
        let backend = "echo-\(channel)"
        let environment = try stage.creditedStation(
            backend, worker: RedactionWorker.echoing(on: channel), secret: secret)

        let evidence = try redactionEvidence(
            backend: backend, task: "REDACTION-006: say back what you were given",
            in: environment)

        // ANTI-VACUITY, before a single absence is claimed. What follows is a
        // list of things that must not be there, and an empty transcript
        // satisfies every one of them.
        let spoken = channel == "stdout" ? spokenOnStdout(evidence.waited)
                                         : spokenOnStderr(evidence.waited)
        #expect(spoken.contains(RedactedCredential.head)
                && spoken.contains(RedactedCredential.tail), """
        the worker's own bytes are not in the `\(channel)` block of the status at all, so \
        every absence below is satisfied by a transcript that was never written rather than \
        by one that was redacted: \(evidence.waited.suffix(600))
        """)
        #expect(evidence.sealed != nil, """
        no sealed generation was written for \(evidence.id), so `output` and the durable \
        bytes are absent rather than redacted.
        """)
        let page = evidence.pages["\(channel).text"] ?? ""
        #expect(servedText(of: page).contains(RedactedCredential.head), """
        the `output` page for \(channel) served no worker bytes, so its absence proves \
        nothing: \(page.prefix(400))
        """)

        // The claim itself: every boundary, and RUNS of the value rather than
        // the whole of it — a marker reading `[redacted sk-red-CLI…]` satisfies
        // "the value is absent" and is exactly what clause 7's last sentence
        // forbids.
        for (what, text) in evidence.everyRendering {
            let run = longestRun(of: secret, in: text)
            #expect(run == nil, """
            \(what) carries \(run?.count ?? 0) bytes of the credential cowork resolved for \
            this dispatch. ADR 006 clause 7 requires an exact occurrence of a resolved \
            credential to be replaced with a redaction marker before cowork persists a \
            record, a diagnostic or a retained transcript entry — and a run this long is \
            the value itself, or a marker quoting it. Found at: \(around(run ?? "", in: text))
            """)
        }
        #expect(canaryIsAbsent)
    }

    /// EVERY occurrence, not the first one.
    ///
    /// Clause 7 is written in the singular — "an exact occurrence" — and a build
    /// can read that as one replacement. `range(of:)` followed by a single
    /// substitution leaves two copies of the value in the transcript with the
    /// first tidily removed, which reads at a glance exactly like a build that
    /// works. Two of the three occurrences are adjacent, which asks the second
    /// half of the same question: a scan that resumes past a match rather than
    /// at the replacement's own end steps straight over its neighbour.
    @Test func `every occurrence goes, including the one touching its neighbour`() throws {
        #expect(canaryIsAbsent)
        let secret = RedactedCredential.cli
        let environment = try stage.creditedStation(
            "thrice", worker: RedactionWorker.echoingThreeTimes(), secret: secret)

        let evidence = try redactionEvidence(
            backend: "thrice", task: "REDACTION-006: say it three times", in: environment)

        #expect(spokenOnStdout(evidence.waited).contains("MIDDLE"), """
        the worker's own bytes never reached the transcript, so nothing below is about \
        which occurrence was replaced: \(evidence.waited.suffix(400))
        """)
        for (what, text) in evidence.everyRendering {
            let run = longestRun(of: secret, in: text)
            #expect(run == nil, """
            \(what) still carries \(run?.count ?? 0) bytes of the credential after a \
            redaction. The worker said it three times, two of them touching: a build that \
            replaces the first match, or that resumes its scan past a match rather than at \
            the replacement, leaves the rest exactly where they were and looks correct in \
            every single-occurrence test: \(around(run ?? "", in: text))
            """)
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.a_resolved_credential_is_at_no_boundary_a_caller_can_read
//: @use-case:end dispatch.providers.a_resolved_secret_stays_out_of_everything_that_is_shown

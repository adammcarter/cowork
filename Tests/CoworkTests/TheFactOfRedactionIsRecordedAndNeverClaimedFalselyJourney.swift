//: @use-case:dispatch.redaction.the_fact_of_redaction_is_recorded_and_never_claimed_falsely
import Foundation
import Testing

/// The journey for
/// `dispatch.redaction.the_fact_of_redaction_is_recorded_and_never_claimed_falsely`.
///
/// ADR 006 clause 7 asks for two things and this row is the second: cowork
/// "replaces an exact occurrence … with an explicit redaction marker AND RECORDS
/// THAT REDACTION OCCURRED". Without it, redacted evidence and evidence that
/// never held a credential are the same artefact, and a reader comparing a
/// transcript against what a worker actually printed has no way to tell a
/// removal from a worker that said something else.
///
/// **These spellings are RED's** — `output-redactions: N` on a status,
/// `redactions: N` on an output page, in both views. Clause 7 requires the fact
/// and does not spell it; somebody had to choose, and choosing here is what
/// lets the row fail on something. Both names sit in the family the surface
/// already speaks: `output: complete`, `output-dropped-bytes: N`,
/// `output-not-text: …`, and `bytes-read`, `bytes-retained`, `bytes-evicted`.
///
/// **`replaced` is not this field and may not become one.** `OutputPages` already
/// emits `replaced: true|false` and it is ADR 020 clause 9's UTF-8 accounting:
/// it answers whether bytes had to be mangled to render them as text. A build
/// that overloaded it would leave a caller unable to tell a credential that was
/// removed from a byte that was not text, so this journey asserts `replaced` is
/// still `false` on a page whose bytes ARE text and whose credential WAS
/// removed.
///
/// **The false-claim arm is half the row.** A build that hard-codes the fact,
/// or derives it from "this backend declares a credential" rather than from a
/// replacement it actually made, passes the first arm and lies on every
/// dispatch that never emitted one.
@Suite
struct TheFactOfRedactionIsRecordedAndNeverClaimedFalselyJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a dispatch whose output held a credential says a redaction happened`()
        throws
    {
        #expect(canaryIsAbsent)
        let environment = try stage.creditedStation(
            "spoke", worker: RedactionWorker.echoing(on: "stdout"),
            secret: RedactedCredential.cli)

        let evidence = try redactionEvidence(
            backend: "spoke", task: "REDACTION-006: say back what you were given",
            in: environment)

        #expect(spokenOnStdout(evidence.waited).contains(RedactedCredential.head), """
        the worker's bytes are not in the transcript, so there was nothing to redact and \
        the fact below would be false if it were reported: \(evidence.waited.suffix(400))
        """)

        let stated = field(RedactionFact.statusKey, in: evidence.waited)
        #expect((Int(stated ?? "") ?? 0) >= 1, """
        the status carries no `\(RedactionFact.statusKey)` a caller can act on — it says \
        `\(stated ?? "nothing at all")`. Clause 7 requires cowork to record THAT redaction \
        occurred, and evidence that was silently altered is evidence a reader will compare \
        against the worker's real output and conclude the worker said something else: \
        \(evidence.waited.prefix(700))
        """)

        for view in ["text", "bytes"] {
            let page = evidence.pages["stdout.\(view)"] ?? ""
            let counted = field(RedactionFact.pageKey, in: page)
            #expect((Int(counted ?? "") ?? 0) >= 1, """
            the `output` page in view `\(view)` carries no `\(RedactionFact.pageKey)` — it \
            says `\(counted ?? "nothing at all")`. The bytes served are redacted in both \
            views, so a caller reading either is owed the same fact: \(page.prefix(500))
            """)
        }

        // The field that is NOT this one, on a page whose bytes are perfectly
        // valid text. A build that overloaded it would flip this to `true`.
        #expect(field(RedactionFact.notThisKey, in: evidence.pages["stdout.text"] ?? "")
                == "false", """
        `\(RedactionFact.notThisKey)` is not `false` on a page holding only ASCII. That \
        field is ADR 020 clause 9's UTF-8 replacement accounting, and a build that reused \
        it to mean "a credential was removed" leaves a caller unable to tell the two apart: \
        \((evidence.pages["stdout.text"] ?? "").prefix(500))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a dispatch that never emitted its credential claims no redaction`() throws {
        #expect(canaryIsAbsent)
        // The same credited row — cowork resolves a credential and puts it in
        // the child environment — and a worker that simply never says it.
        let environment = try stage.creditedStation(
            "quiet", worker: RedactionWorker.sayingNothingSecret(),
            secret: RedactedCredential.cli)

        let evidence = try redactionEvidence(
            backend: "quiet", task: "REDACTION-006: say something ordinary", in: environment)

        #expect(spokenOnStdout(evidence.waited).contains(RedactedCredential.head), """
        this worker said nothing at all, so there is no honest report to compare against: \
        \(evidence.waited.suffix(400))
        """)

        let stated = field(RedactionFact.statusKey, in: evidence.waited)
        #expect(stated == nil || stated == "0", """
        the status claims `\(RedactionFact.statusKey): \(stated ?? "")` for a dispatch whose \
        output never contained the credential. A count derived from "this backend declares \
        a credential" rather than from a replacement actually made is a false statement \
        about evidence, and it is exactly the statement ADR 001 clause 7 forbids: \
        \(evidence.waited.prefix(700))
        """)
        for view in ["text", "bytes"] {
            let counted = field(RedactionFact.pageKey, in: evidence.pages["stdout.\(view)"] ?? "")
            #expect(counted == nil || counted == "0", """
            the `output` page in view `\(view)` claims `\(RedactionFact.pageKey): \
            \(counted ?? "")` for bytes that never held a credential.
            """)
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.the_fact_of_redaction_is_recorded_and_never_claimed_falsely

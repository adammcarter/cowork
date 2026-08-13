//: @use-case:dispatch.providers.a_resolved_secret_stays_out_of_everything_that_is_shown
import Foundation
import Testing

/// A value shaped like a credential a provider actually issues — fifty bytes,
/// which is an OpenAI-style key's own length.
///
/// **The length is the assertion, not decoration.** The floor on what may be
/// used as a redaction pattern exists so that a "credential" which is an
/// ordinary English word cannot eat a transcript; it is meaningless unless it
/// sits far below what anybody actually holds. A build that raised the floor
/// anywhere near a real key's length stops protecting every key there is, and
/// says nothing while it does — so the sentinel here is a real key's length and
/// not a convenient short one.
///
/// It shares no prefix with any other slice's sentinel, and after the tag it is
/// nothing but mixed-case alphanumerics — which is what a real key is, and what
/// this suite needs.
///
/// **Measured, 2026-08-13, and the reason the tail is not words.** The first
/// spelling of this value read `sk-pvd-006-RESOLVED-PROVIDER-VALUE-…`, and the
/// listing failed the run check on `PROVIDER` — eight bytes shared with the
/// task this journey dispatches. The assertion was right and the FIXTURE was
/// wrong: a sentinel made of English can be found in text that never carried
/// it, and a run check is only meaningful when a hit cannot have come from
/// anywhere else on the surface being read.
private let providerSecret = "sk-pvd-006-a7Kq2Ln9Rt4Xw8Zc3Vb6Ym1Ds5Hf0Jg7Pu2Ke9Nx"

private let shownTask = "PROVIDERS-006: say back what you were given, and nothing else"

/// The journey for
/// `dispatch.providers.a_resolved_secret_stays_out_of_everything_that_is_shown`.
///
/// ADR 006 clause 7. The value cowork resolved travels from the place that
/// resolved it to the place that writes bytes down, so a worker echoing the key
/// it was handed has it replaced before anything is persisted.
///
/// ```
///   WHAT THIS ROW ADDS TO THE REDACTION ROWS BESIDE IT
///
///   the LISTING          `list` is a surface a caller reads and no redaction
///                        journey reads it. A row is supposed to be metadata
///                        and never a transcript, so nothing of the value can
///                        reach it — and that is a claim, not a tautology,
///                        until something asserts it.
///   the FACT             a build that stopped redacting would also stop
///                        CLAIMING a redaction. Asserting the count is the
///                        positive half: an absence check alone is satisfied
///                        by a build that redacts nothing and by one that
///                        drops the transcript, and the count tells them apart.
///   a REAL KEY'S LENGTH  fifty bytes, so the pattern floor is measured
///                        against something somebody would actually hold.
/// ```
///
/// **Anti-vacuity runs through every assertion here.** Each claim below is an
/// absence, and absence is what a refused dispatch, an unwritten transcript or
/// an empty page produce perfectly. So the worker's own markers must still be
/// present at each surface, the dispatch must appear in the listing by its own
/// identifier, and cowork must say out loud that it removed something.
@Suite
struct AResolvedSecretIsAtNoSurfaceThatIsShownJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a key the worker said back is at no surface a caller is shown`() throws {
        #expect(canaryIsAbsent)
        let environment = try stage.creditedStation(
            "echoing-key", worker: RedactionWorker.echoing(on: "stdout"),
            secret: providerSecret)

        let evidence = try redactionEvidence(backend: "echoing-key", task: shownTask,
                                             in: environment)

        // ANTI-VACUITY, before a single absence is claimed. The worker ran, its
        // bytes were retained, and there is a sealed generation to look in.
        let spoken = spokenOnStdout(evidence.waited)
        #expect(spoken.contains(RedactedCredential.head)
                && spoken.contains(RedactedCredential.tail), """
        the worker's own bytes are not in the transcript at all, so every absence below is \
        satisfied by a dispatch that never produced anything rather than by one that was \
        redacted: \(evidence.waited.suffix(600))
        """)
        #expect(evidence.sealed != nil, """
        no sealed generation was written for \(evidence.id), so the durable bytes are absent \
        rather than redacted.
        """)

        // THE POSITIVE HALF. A build that resolved the key and then carried it
        // nowhere near the bytes it writes down would satisfy every absence
        // here — and would also report, truthfully, that it removed nothing.
        let claimed = field(RedactionFact.statusKey, in: evidence.reported)
        #expect(claimed != nil, """
        the status does not carry `\(RedactionFact.statusKey)` at all, so a caller cannot tell \
        a transcript cowork edited from one it did not: \(evidence.reported.prefix(600))
        """)
        #expect(claimed != "0", """
        cowork says it removed nothing from a transcript whose worker printed the key it was \
        handed. Either the value never reached the bytes being written, or it reached them and \
        was published: \(evidence.reported.prefix(600))
        """)

        // THE CLAIM. Runs of the value rather than the whole of it: a marker
        // reading `[redacted sk-pvd…]` satisfies "the value is absent" and
        // discloses its head, which is the sentence clause 7 ends on.
        for (what, text) in evidence.everyRendering {
            let run = longestRun(of: providerSecret, in: text)
            #expect(run == nil, """
            \(what) carries \(run?.count ?? 0) bytes of the credential cowork resolved for this \
            dispatch. A key this length is far above any defensible floor on what may be used \
            as a pattern, so nothing about its length excuses it being here: \
            \(around(run ?? "", in: text))
            """)
        }
        #expect(canaryIsAbsent)
    }

    @Test func `the listing is a surface too, and carries no part of the key`() throws {
        // `list` is read by a second process, off the records on disk, exactly
        // as a user's own `list` is — and it is the one surface the redaction
        // rows beside this one never look at. A row is metadata and never a
        // transcript, so nothing of the value can be here; that is a claim
        // about the enumeration path and not a consequence of the capture path.
        #expect(canaryIsAbsent)
        let environment = try stage.creditedStation(
            "listed-key", worker: RedactionWorker.echoing(on: "stderr"),
            secret: providerSecret)

        let evidence = try redactionEvidence(backend: "listed-key", task: shownTask,
                                             in: environment)
        let page = try listedPage(from: environment)

        #expect(spokenOnStderr(evidence.waited).contains(RedactedCredential.head), """
        the worker's bytes never reached the transcript on this channel, so this dispatch had \
        no key to disclose anywhere: \(evidence.waited.suffix(600))
        """)
        #expect(!page.isError, "the listing came back as an error: \(page.raw.prefix(400))")
        #expect(page.row(evidence.id) != nil, """
        the dispatch that echoed the key is not in the listing at all, so its carrying no part \
        of the key says nothing about what a listing discloses: \(page.raw.prefix(600))
        """)
        let run = longestRun(of: providerSecret, in: page.raw)
        #expect(run == nil, """
        the listing carries \(run?.count ?? 0) bytes of the credential cowork resolved. A row \
        is metadata and never a transcript, and this one is being read by a process that never \
        supervised the work: \(around(run ?? "", in: page.raw))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.providers.a_resolved_secret_stays_out_of_everything_that_is_shown

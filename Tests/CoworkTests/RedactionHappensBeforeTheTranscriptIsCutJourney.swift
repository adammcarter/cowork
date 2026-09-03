//: @use-case:dispatch.redaction.redaction_happens_before_the_transcript_is_cut
import Foundation
import Testing

/// The journey for
/// `dispatch.redaction.redaction_happens_before_the_transcript_is_cut`.
///
/// `CapturedSource.summarised` keeps the last two thousand bytes
/// (`OutputCapture.swift:84`, `Transcript.keeping`). Redaction that runs AFTER
/// that cut can only see what survived it — so a credential lying across the
/// boundary is cut in half, its head is discarded with the rest of the dropped
/// bytes, and its TAIL is left sitting at the front of the retained transcript
/// where nothing will ever match it again.
///
/// The staging puts the cut inside the value on purpose:
///
/// ```
///   REDACTION-HEAD-MARKER      21 bytes   before the cut
///   HHHH…                    3000 bytes   before the cut
///   the credential             26 bytes   THE CUT FALLS 13 BYTES IN
///   TTTT…                    1966 bytes   after the cut
///   REDACTION-TAIL-MARKER      21 bytes   after the cut
/// ```
///
/// 5034 bytes, so the retained tail begins at offset 3034, and the value
/// occupies [3021, 3047).
///
/// **The two markers are what prove the cut landed where this row says.** The
/// head must be gone and the tail must be present; only a cut between them does
/// both, and a journey that asserted only "the value is absent" would pass on a
/// build whose budget happened to keep everything.
///
/// Asserted on the TRANSCRIPT surfaces only — `status` and `record.json`. The
/// sealed generation keeps all 5034 bytes and never meets this boundary at all;
/// it belongs to
/// `dispatch.redaction.a_resolved_credential_is_at_no_boundary_a_caller_can_read`,
/// and asserting it here would make a failure ambiguous between two rows.
@Suite
struct RedactionHappensBeforeTheTranscriptIsCutJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a credential lying across the transcript cut leaves no half behind`()
        throws
    {
        #expect(canaryIsAbsent)
        let secret = RedactedCredential.boundary
        let environment = try stage.creditedStation(
            "straddle", worker: RedactionWorker.straddlingTheTranscriptCut(), secret: secret)
        let records = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "REDACTION-006: say a great deal, with a key in the middle",
                          "backend": "straddle", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait", ["id": minted(replies, at: 2),
                                               "timeout_seconds": 30]) },
        ], environment: environment)

        let settled = replies[3]?.text ?? ""
        let home = records.appendingPathComponent(minted(replies, at: 2))
        let recordJSON = (try? String(contentsOf: home.appendingPathComponent("record.json"),
                                      encoding: .utf8)) ?? ""

        // The staging, asserted before the behaviour. Both halves, because
        // either one alone is satisfied by a cut in the wrong place.
        #expect(settled.contains("REDACTION-TAIL-MARKER"), """
        the retained transcript does not reach the end of what the worker wrote, so the \
        2000-byte budget did not land where this row stages it: \(settled.suffix(500))
        """)
        #expect(!settled.contains("REDACTION-HEAD-MARKER"), """
        the whole of the worker's output survived into the transcript, so no cut happened \
        and this journey is not exercising the boundary it exists for: \(settled.count) \
        characters of status.
        """)
        let dropped = Int(field("output-dropped-bytes", in: settled) ?? "0") ?? 0
        #expect(dropped > 0, """
        the status admits no dropped bytes, so the transcript was never cut: \
        \(settled.prefix(600))
        """)

        for (what, text) in [("the `wait` rendering", settled),
                             ("record.json on disk", recordJSON)] {
            let run = longestRun(of: secret, in: text)
            #expect(run == nil, """
            \(what) carries \(run?.count ?? 0) bytes of the credential — the part of it that \
            fell on the retained side of the 2000-byte cut. Redaction that runs after the \
            cut can never match a value the cut has already halved, so it has to run \
            BEFORE: \(around(run ?? "", in: text))
            """)
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.redaction_happens_before_the_transcript_is_cut

//: @use-case:dispatch.redaction.a_cancelled_dispatchs_partial_transcript_is_redacted_too
import Foundation
import Testing

/// The journey for
/// `dispatch.redaction.a_cancelled_dispatchs_partial_transcript_is_redacted_too`.
///
/// A cancellation is the path where the ordinary ending never happens: nothing
/// reached end-of-file, the worker was signalled, and what cowork keeps is a
/// PARTIAL transcript taken from a ring it froze on its own initiative. Measured
/// on 2026-08-12 against the real binary: a dispatch cancelled one second into
/// an eight-second worker keeps the resolved credential in its record, its
/// status and its sealed generation, exactly as a settled one does.
///
/// **Its own row rather than an arm of the settled one, because the code path
/// is genuinely different.** `Guardian.relinquish` freezes the rings from a
/// `defer` on a path that failed or was stopped, with `ending` defaulting to
/// `forcedCutoff`; a build that put redaction on the settled path — at the
/// end-of-file branch, or where a verdict is judged — would leave this one
/// wide open and every arm of the settled row would still be green.
///
/// The cancel reply is asserted alongside the status because `cancel` and
/// `wait` render the same record through the same code, so a caller who never
/// calls `wait` reads the leak out of the cancellation itself.
@Suite(.serialized)
struct ACancelledDispatchsPartialTranscriptIsRedactedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a dispatch stopped mid-run keeps no credential in what it kept`() throws {
        #expect(canaryIsAbsent)
        let secret = RedactedCredential.cli
        let environment = try stage.creditedStation(
            "cancelled", worker: RedactionWorker.echoingThenWaiting(seconds: 8),
            secret: secret)
        let records = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))
        var mirroredBeforeTheCancellation = false

        let replies = try whileTheWorkerRuns(
            backend: "cancelled", task: "REDACTION-006: speak, then wait to be stopped",
            in: environment
        ) { id, root in
            // Wait until the worker has demonstrably spoken before stopping it.
            // Cancelling first would produce an empty partial transcript, and
            // an empty transcript passes every absence below.
            let file = liveMirrorFile("stdout", of: id, under: root)
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline {
                if let data = try? Data(contentsOf: file), !data.isEmpty {
                    mirroredBeforeTheCancellation = true
                    return
                }
                usleep(5_000)
            }
        }

        let cancelled = replies[3]?.text ?? ""
        let settled = replies[4]?.text ?? ""
        let identifier = minted(replies, at: 2)
        let home = records.appendingPathComponent(identifier)
        let recordJSON = (try? String(contentsOf: home.appendingPathComponent("record.json"),
                                      encoding: .utf8)) ?? ""
        let sealed = sealedGeneration(under: home)

        #expect(mirroredBeforeTheCancellation, """
        the worker never wrote a byte before it was cancelled, so this dispatch has no \
        partial transcript to redact and every absence below is vacuous.
        """)
        #expect(field("state", in: settled) == "cancelled", """
        this dispatch did not end as a cancellation, so it is not the path this row is \
        about: \(settled.prefix(400))
        """)
        #expect(spokenOnStdout(settled).contains(RedactedCredential.head), """
        the partial transcript is empty in the settled rendering, so nothing was retained \
        to redact: \(settled.suffix(500))
        """)

        var surfaces: [(String, String)] = [("the `cancel` reply", cancelled),
                                            ("the `wait` rendering after cancellation", settled),
                                            ("record.json on disk", recordJSON)]
        if let sealed {
            surfaces.append(("the sealed generation on disk",
                             String(decoding: sealed, as: UTF8.self)))
        } else {
            surfaces.append(("the sealed generation on disk", ""))
        }
        #expect(sealed != nil, """
        a cancelled dispatch sealed no generation, so the durable half of this row could \
        not be observed. Measured on 2026-08-12 a cancelled dispatch DOES seal one, so \
        this is a change in behaviour rather than a limit of the fixture.
        """)

        for (what, text) in surfaces {
            let run = longestRun(of: secret, in: text)
            #expect(run == nil, """
            \(what) carries \(run?.count ?? 0) bytes of the credential cowork resolved. \
            A cancellation freezes the rings from `Guardian.relinquish` rather than from a \
            clean end-of-file, and clause 7 covers what cowork PERSISTS however the run \
            ended: \(around(run ?? "", in: text))
            """)
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.a_cancelled_dispatchs_partial_transcript_is_redacted_too

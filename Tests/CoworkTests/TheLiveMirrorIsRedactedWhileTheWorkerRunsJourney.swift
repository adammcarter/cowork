//: @use-case:dispatch.redaction.the_live_mirror_is_redacted_while_the_worker_runs
import Foundation
import Testing

/// The journey for
/// `dispatch.redaction.the_live_mirror_is_redacted_while_the_worker_runs`.
///
/// **The mirror is the hole a seal-time fix leaves open, and it is the worst of
/// the five.** `<records>/d_*/live/stdout` is an ordinary plaintext file that
/// grows while the worker runs, and it is REMOVED when the dispatch ends — so a
/// leak here is readable by anything on the machine for the life of the run and
/// then leaves no trace at all. A post-mortem sweep of a records root sees
/// nothing; measured on 2026-08-12, the resolved credential was in that file
/// within a few milliseconds of the worker printing it.
///
/// ```
///   CaptureRing.freezeAndSnapshot  ─→ transcript · record.json · sealed bytes
///   CaptureRing.read(since:)       ─→ LiveMirror.append ─→ live/stdout
/// ```
///
/// The mirror reads the ring through a SECOND door. Redacting at the freeze
/// closes the top line and nothing else, which is exactly why this is its own
/// row and why the row is graded on the FILE rather than on any rendering
/// downstream of it.
///
/// **Sampled rather than read once at the end.** A credential that was in the
/// file for one 5ms flush and was superseded later was still on disk and still
/// readable; the row is about what the file EVER held, so the journey watches it
/// change.
@Suite(.serialized)
struct TheLiveMirrorIsRedactedWhileTheWorkerRunsJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `the plaintext mirror on disk never holds a credential cowork resolved`()
        throws
    {
        #expect(canaryIsAbsent)
        let secret = RedactedCredential.live
        let emitted = RedactedCredential.surrounded(secret)
        let environment = try stage.creditedStation(
            "mirrored", worker: RedactionWorker.echoingThenWaiting(seconds: 8),
            secret: secret)
        var samples: [Data] = []
        var accounted: String?

        _ = try whileTheWorkerRuns(
            backend: "mirrored", task: "REDACTION-006: speak while somebody watches",
            in: environment
        ) { id, records in
            samples = sampledWhileWriting(liveMirrorFile("stdout", of: id, under: records),
                                          forSeconds: 1.5)
            // The account is the ring's own byte count, and it is the anti-vacuity
            // guard that does not depend on how a build chooses to hold bytes
            // back: reaching the true count proves every byte the worker wrote
            // reached the ring the mirror reads from.
            accounted = liveAccountField(
                "bytes-read", of: liveMirrorFile("stdout.account", of: id, under: records),
                untilItSays: "\(emitted.utf8.count)")
        }

        #expect(accounted == "\(emitted.utf8.count)", """
        the live account never reported the \(emitted.utf8.count) bytes this worker wrote — \
        it reported \(accounted ?? "no bytes-read at all"). Either the bytes never reached \
        the ring, in which case everything below is vacuous, or `bytes-read` is being \
        derived from redacted bytes, which is the false-loss claim ADR 020 forbids.
        """)
        #expect(samples.contains { !$0.isEmpty }, """
        the mirror file never held a byte while the worker ran. A mirror that publishes \
        nothing until the dispatch ends is not a live mirror — the directory is removed at \
        seal, so nothing would ever be observable through it.
        """)
        #expect(samples.contains { String(decoding: $0, as: UTF8.self).contains("REDAC") }, """
        the mirror never carried any of the worker's own bytes, so its not carrying the \
        credential proves nothing.
        """)

        for (index, sample) in samples.enumerated() {
            let run = longestRun(of: secret, in: sample)
            #expect(run == nil, """
            the live mirror held \(run?.count ?? 0) bytes of the resolved credential at \
            sample \(index + 1) of \(samples.count). This file is plaintext on disk while \
            the worker runs and is deleted when it ends, so a fix that covers only the \
            sealed record and the `output` pages leaves this open and leaves no evidence \
            that it was ever open: \(around(run ?? "", in: String(decoding: sample, as: UTF8.self)))
            """)
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.the_live_mirror_is_redacted_while_the_worker_runs

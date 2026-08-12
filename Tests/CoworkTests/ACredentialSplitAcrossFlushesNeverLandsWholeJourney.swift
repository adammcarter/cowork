//: @use-case:dispatch.redaction.a_credential_split_across_live_flushes_never_lands_whole
import Foundation
import Testing

/// The journey for
/// `dispatch.redaction.a_credential_split_across_live_flushes_never_lands_whole`.
///
/// `LiveMirror` flushes every five milliseconds and appends whatever the ring
/// has produced since its cursor (`LiveMirror.swift:37`, `:48`, `:68`). A worker
/// that writes half a credential, pauses, and writes the rest hands the mirror
/// two chunks, NEITHER of which contains the value — and a build that redacts
/// each flush as it arrives writes both halves out and reassembles the secret on
/// disk, in one piece, for anything on the machine to read.
///
/// Measured on 2026-08-12: a worker printing the value in two pieces 400ms apart
/// produced `live/stdout` holding the whole value.
///
/// **The row is deliberately strict, and the strictness is the point.** No
/// sample of the file may hold SIX bytes of the value — not the first half on
/// its own, not the second. A flush boundary is not a place where a partial
/// disclosure becomes acceptable, and the only implementation that satisfies
/// this is one that holds back a tail window long enough to contain any pattern
/// it is matching. That costs the mirror a little freshness, and the cost is the
/// decision: a mirror that is a few bytes behind is worth a mirror that cannot
/// be made to spell a credential by a worker choosing where to pause.
@Suite(.serialized)
struct ACredentialSplitAcrossFlushesNeverLandsWholeJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a value written in two pieces never appears whole in the mirror`() throws {
        #expect(canaryIsAbsent)
        let secret = RedactedCredential.split
        let emitted = RedactedCredential.surrounded(secret)
        // Split inside the value rather than at either edge, so neither piece is
        // the value and neither is empty.
        let environment = try stage.creditedStation(
            "split", worker: RedactionWorker.splitting(secret, at: 10), secret: secret)
        var samples: [Data] = []
        var accounted: String?

        _ = try whileTheWorkerRuns(
            backend: "split", task: "REDACTION-006: speak in pieces, with a pause",
            in: environment
        ) { id, records in
            samples = sampledWhileWriting(liveMirrorFile("stdout", of: id, under: records),
                                          forSeconds: 2.5)
            accounted = liveAccountField(
                "bytes-read", of: liveMirrorFile("stdout.account", of: id, under: records),
                untilItSays: "\(emitted.utf8.count)")
        }

        #expect(accounted == "\(emitted.utf8.count)", """
        the ring never accounted for all \(emitted.utf8.count) bytes this worker wrote in \
        pieces — it reported \(accounted ?? "no bytes-read at all"). The pieces never \
        arrived, so nothing below is about reassembly.
        """)
        #expect(samples.count >= 2, """
        the mirror file changed \(samples.count) time(s), so the two writes were never seen \
        as two — this journey did not stage the boundary it is about.
        """)

        for (index, sample) in samples.enumerated() {
            let run = longestRun(of: secret, in: sample)
            #expect(run == nil, """
            the live mirror held \(run?.count ?? 0) bytes of the resolved credential at \
            sample \(index + 1) of \(samples.count), assembled out of two writes that were \
            each harmless on their own. A redactor that matches within one flush and \
            appends the result cannot see this, and the file is the disclosure: \
            \(around(run ?? "", in: String(decoding: sample, as: UTF8.self)))
            """)
        }
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.redaction.a_credential_split_across_live_flushes_never_lands_whole

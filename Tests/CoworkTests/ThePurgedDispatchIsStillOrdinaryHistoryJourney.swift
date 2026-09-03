//: @use-case:dispatch.purge.the_record_outlives_its_bytes
import Foundation
import Testing

/// The journey for `dispatch.purge.the_record_outlives_its_bytes`.
///
/// The frame, decided rather than derived: **only the output bytes die.**
///
/// ```
///   WHAT GOES        the sealed generation. the transcript, and only it.
///   WHAT STAYS       what the dispatch was, when it ran, which backend
///                    took it, and how it ended — for ever.
/// ```
///
/// So `list` and `status` keep working on a purged dispatch and only `output`
/// changes its answer. A quota that took the record with the bytes would be a
/// disk budget that erases history, which is a different and much worse product
/// than the one that was asked for — and it would break the separation the
/// verdict plane already relies on, where losing a transcript can never make an
/// outcome unprovable.
@Suite
struct ThePurgedDispatchIsStillOrdinaryHistoryJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    private func station(_ name: String, ceiling: Int) throws -> [String: String] {
        try stage.configured(
            stage.backend(name, running: try stage.script(name, noisyWorker(lines: 1200)))
                + sealedCeiling(ceiling))
    }

    private func status(_ id: String, in environment: [String: String]) throws -> String {
        let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                              environment: environment)
        return replies[2]?.text ?? ""
    }

    // The private `field(_:of:)` that used to sit here is gone, and its call
    // sites now use the shared `field(_:in:)`. It was a fourth spelling of the
    // same reader and, like the shared one before it was cut, it scanned the
    // transcript too — so a worker printing `state: ` or `verdict: ` onto its
    // own stdout could answer a question about the record. Worse here than
    // anywhere: this journey compares one key BEFORE and AFTER a purge changes
    // the transcript, so a forged value read before and gone after would look
    // exactly like the purge having damaged the record.

    @Test func `a purged dispatch keeps its row, its state and its verdict`() throws {
        #expect(canaryIsAbsent)
        // Two generations fit under this ceiling and four do not, so the first
        // pair is snapshotted while it is whole and the second pair is what
        // takes the ceiling past its bound.
        let environment = try station("history", ceiling: 262_144)
        let early = try ranInOrder(2, to: "history", in: environment, labelled: "the early runs")
        let oldest = early[0]

        let before = try status(oldest, in: environment)
        #expect(field("state", in: before) == "succeeded", "\(before.prefix(400))")
        let verdictBefore = try #require(field("verdict", in: before), "\(before.prefix(400))")

        let overflowing = try ranInOrder(2, to: "history", in: environment,
                                         labelled: "the runs that overflow")

        let page = try outputPage(from: environment, id: oldest, source: "stdout")
        #expect(page.state == "purged", """
        nothing was reclaimed, so there is no purged dispatch for the rest of this row to be \
        about: \(page.summary)
        """)

        // The reclaim takes what it must and NOTHING MORE, and until now nothing
        // here said so: every assertion in this suite is about the generation
        // that went, so a build that emptied the whole root on every overflow
        // satisfied all of them. Four generations of about 76,800 bytes against
        // a 262,144-byte ceiling means removing exactly ONE brings the root back
        // under it — so one is the whole of what may go.
        let everyRun = early + overflowing
        let states = try everyRun.map {
            try outputPage(from: environment, id: $0, source: "stdout").state ?? "<no state>"
        }
        #expect(states.filter({ $0 == "purged" }).count == 1, """
        \(states.filter({ $0 == "purged" }).count) of \(everyRun.count) transcripts were \
        reclaimed where one was enough to get back under the ceiling. A purge that keeps going \
        past its own stop condition takes the transcript it has just written along with the \
        one it needed: \(zip(everyRun, states).map { "\($0.0.suffix(8))=\($0.1)" })
        """)
        let newest = try outputPage(from: environment, id: overflowing[1], source: "stdout")
        #expect(newest.state == "available", """
        the run that CAUSED the overflow lost its own transcript. The caller asked for this work \
        and it is the one answer they have not read yet: \(newest.summary)
        """)
        #expect(newest.bytes?.isEmpty == false, """
        the newest generation is `available` and carries no bytes, so the page is a shell of a \
        transcript rather than the transcript: \(newest.summary)
        """)

        let after = try status(oldest, in: environment)
        #expect(field("state", in: after) == "succeeded", """
        the dispatch's own ending changed when its bytes went. a transcript and an outcome are \
        two planes and the quota may only reach one of them: \(after.prefix(400))
        """)
        #expect(field("verdict", in: after) == verdictBefore, """
        the verdict was \(verdictBefore) before the purge and \(field("verdict", in: after) ?? "absent") \
        after it: \(after.prefix(400))
        """)
        #expect(FileManager.default.fileExists(atPath: recordFile(of: oldest,
                                                                  under: records).path), """
        the record was deleted with the bytes. what a dispatch was and how it ended survives \
        for ever; only the transcript is in the quota's reach.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a purged dispatch is still a row in the listing`() throws {
        let environment = try station("listed", ceiling: 262_144)
        let early = try ranInOrder(2, to: "listed", in: environment, labelled: "the early runs")
        let oldest = early[0]

        let before = try #require(try listedPage(from: environment).row(oldest),
                                  "the run is not listed even before anything is reclaimed")
        _ = try ranInOrder(2, to: "listed", in: environment, labelled: "the runs that overflow")

        let page = try outputPage(from: environment, id: oldest, source: "stdout")
        #expect(page.state == "purged", "nothing was reclaimed: \(page.summary)")

        let listing = try listedPage(from: environment)
        let after = try #require(listing.row(oldest), """
        a dispatch vanished from `list` when its transcript was reclaimed, so a disk budget \
        became a way of erasing history: \(listing.raw.prefix(500))
        """)
        #expect(after.fields["state"] == before.fields["state"], "\(listing.raw.prefix(500))")
        #expect(after.fields["verdict"] == before.fields["verdict"], "\(listing.raw.prefix(500))")
        #expect(after.fields["backend-display"] == before.fields["backend-display"],
                "\(listing.raw.prefix(500))")
    }
}
//: @use-case:end dispatch.purge.the_record_outlives_its_bytes

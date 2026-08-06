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
        let replies = try ask([.initialize, .initialized, .call(id: 2, "status", ["id": id])],
                              environment: environment)
        return replies[2]?.text ?? ""
    }

    /// One `key: value` line out of a status, so a before-and-after compares
    /// the fact rather than the whole rendering — which carries a transcript
    /// that the purge may legitimately change.
    private func field(_ key: String, of status: String) -> String? {
        status.split(separator: "\n", omittingEmptySubsequences: false)
            .first { $0.hasPrefix("\(key): ") }
            .map { String($0.dropFirst(key.count + 2)) }
    }

    @Test func `a purged dispatch keeps its row, its state and its verdict`() throws {
        #expect(canaryIsAbsent)
        // Two generations fit under this ceiling and four do not, so the first
        // pair is snapshotted while it is whole and the second pair is what
        // takes the ceiling past its bound.
        let environment = try station("history", ceiling: 262_144)
        let early = try ranInOrder(2, to: "history", in: environment, labelled: "the early runs")
        let oldest = early[0]

        let before = try status(oldest, in: environment)
        #expect(field("state", of: before) == "succeeded", "\(before.prefix(400))")
        let verdictBefore = try #require(field("verdict", of: before), "\(before.prefix(400))")

        _ = try ranInOrder(2, to: "history", in: environment, labelled: "the runs that overflow")

        let page = try outputPage(from: environment, id: oldest, source: "stdout")
        #expect(page.state == "purged", """
        nothing was reclaimed, so there is no purged dispatch for the rest of this row to be \
        about: \(page.summary)
        """)

        let after = try status(oldest, in: environment)
        #expect(field("state", of: after) == "succeeded", """
        the dispatch's own ending changed when its bytes went. a transcript and an outcome are \
        two planes and the quota may only reach one of them: \(after.prefix(400))
        """)
        #expect(field("verdict", of: after) == verdictBefore, """
        the verdict was \(verdictBefore) before the purge and \(field("verdict", of: after) ?? "absent") \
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

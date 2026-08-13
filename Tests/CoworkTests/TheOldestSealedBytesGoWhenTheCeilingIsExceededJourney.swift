//: @use-case:dispatch.purge.the_quota_is_the_only_thing_that_deletes
import Foundation
import Testing

/// The journey for `dispatch.purge.the_quota_is_the_only_thing_that_deletes`.
///
/// `sealed_bytes_total` is parsed, validated and refused at load when it bounds
/// nothing — and enforced by nobody, so sealed generations accumulate until the
/// disk runs out. This is the enforcement, and it is the ONLY thing that ever
/// deletes a generation:
///
/// ```
///   no age rule       it could disagree with the quota about why
///                     something vanished
///   no `purge` tool   it would make losing evidence a deliberate act
///   no schedule       nothing goes while there is room for it
/// ```
///
/// So the trigger is one fact and nothing else: a seal would take the sealed
/// bytes past the ceiling. Under a ceiling nothing exceeds, an old generation
/// is exactly as safe as a new one — which is the arm that keeps this row from
/// passing on a build that simply deletes things.
@Suite
struct TheOldestSealedBytesGoWhenTheCeilingIsExceededJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// A backend that emits `lines` × 64 bytes, under a stated ceiling.
    private func station(_ name: String, lines: Int, ceiling: Int) throws -> [String: String] {
        try stage.configured(
            stage.backend(name, running: try stage.script(name, noisyWorker(lines: lines)))
                + sealedCeiling(ceiling))
    }

    /// What ONE dispatch's generations occupy on this disk right now, in bytes.
    ///
    /// `sealedBytesOnDisk` is the whole root, and the two boundary tests below
    /// are arithmetic about one generation as well as about the sum. Zero for a
    /// dispatch whose generation has been reclaimed, which is a fact those
    /// assertions read rather than an absence they trip over.
    private func bytesSealed(by id: String) -> Int {
        sealedGenerations(under: records)
            .filter { $0.dispatch == id }
            .reduce(0) { $0 + $1.bytes }
    }

    @Test func `the oldest generation goes when the sealed bytes pass the ceiling`() throws {
        #expect(canaryIsAbsent)
        // Four generations of roughly 76,800 bytes against a 262,144-byte
        // ceiling: three fit, the fourth does not, and one removal is enough.
        let ceiling = 262_144
        let environment = try station("filler", lines: 1200, ceiling: ceiling)
        let identifiers = try ranInOrder(4, to: "filler", in: environment)

        let onDisk = sealedBytesOnDisk(under: records)
        #expect(onDisk <= ceiling, """
        the sealed generations occupy \(onDisk) bytes against a ceiling of \(ceiling). the \
        budget is parsed, validated and refused at load when it bounds nothing — and then \
        enforced by nobody, which is a machine running under no disk limit at all:
        \(sealedBytesBreakdown(under: records))
        """)

        let newest = try outputPage(from: environment, id: identifiers[3], source: "stdout")
        #expect(newest.state == "available", """
        the run that caused the ceiling to be exceeded is the one that must survive it. \
        purging the newest would make the quota an elaborate way of losing the transcript a \
        caller is about to read: \(newest.summary)
        """)

        let oldest = try outputPage(from: environment, id: identifiers[0], source: "stdout")
        #expect(oldest.state == "purged", """
        the oldest sealed generation is still readable, so nothing was reclaimed: \
        \(oldest.summary)
        """)
        #expect(oldest.reason == "generation_deleted", "\(oldest.summary)")
        #expect(oldest.bytes == nil, "bytes came back from a generation the ceiling reclaimed")
        #expect(canaryIsAbsent)
    }

    @Test func `nothing is removed while there is room for it`() throws {
        // The arm that says the quota is the ONLY thing that deletes. Age is
        // not a reason, count is not a reason, and having been read is not a
        // reason: under a ceiling nothing exceeds, the first run is exactly as
        // readable as the last.
        let environment = try station("roomy", lines: 1200, ceiling: 8_388_608)
        let identifiers = try ranInOrder(4, to: "roomy", in: environment)

        for (index, id) in identifiers.enumerated() {
            let page = try outputPage(from: environment, id: id, source: "stdout")
            #expect(page.state == "available", """
            run \(index) of four was removed under a ceiling with room for forty of them, so \
            something other than the quota is deleting generations: \(page.summary)
            """)
        }
    }

    @Test func `bytes that reach the ceiling exactly are not bytes that passed it`() throws {
        #expect(canaryIsAbsent)
        // THE BOUNDARY, and the one arithmetic the tests above cannot reach:
        // every ceiling they name is comfortably over or comfortably under. The
        // quota acts on bytes that EXCEED the budget and never on bytes that
        // reach it, so at a usage equal to the ceiling to the byte, nothing is
        // removed. A build guarding `usage >= ceiling` reclaims the oldest
        // generation here — a transcript deleted to make room the disk already
        // had.
        //
        // The ceiling has to be written before anything runs and the bytes can
        // only be counted after, so it is arrived at in two passes over ONE
        // records root: three runs under a ceiling nothing exceeds establish
        // what one of these generations costs, and the fourth is dispatched
        // under a ceiling that is exactly what the disk will hold once it has
        // sealed. Identical worker, identical configuration, identical payload —
        // so the fourth generation is the size the first three were, and that
        // premise is asserted below rather than assumed.
        let roomy = try station("edge", lines: 1200, ceiling: 8_388_608)
        let earlier = try ranInOrder(3, to: "edge", in: roomy, labelled: "measuring a generation")
        let sizes = earlier.map { bytesSealed(by: $0) }

        let uniform = sizes.count == 3 && sizes.allSatisfy { $0 > 0 && $0 == sizes[0] }
        #expect(uniform, """
        three runs of one worker under one configuration sealed \(sizes) bytes, so the fourth \
        cannot be predicted from them and this journey cannot place the ceiling on the boundary \
        it exists to test:
        \(sealedBytesBreakdown(under: records))
        """)
        let ceiling = sealedBytesOnDisk(under: records) + sizes[0]

        let exact = try station("edge", lines: 1200, ceiling: ceiling)
        let last = try ranInOrder(1, to: "edge", in: exact,
                                  labelled: "the run that lands on the ceiling")[0]

        #expect(bytesSealed(by: last) == sizes[0], """
        the run that was meant to land on the ceiling sealed \(bytesSealed(by: last)) bytes \
        against the \(sizes[0]) each of its predecessors did, so the disk missed the boundary by \
        the difference and nothing below is about the boundary:
        \(sealedBytesBreakdown(under: records))
        """)

        let onDisk = sealedBytesOnDisk(under: records)
        #expect(onDisk == ceiling, """
        the sealed generations occupy \(onDisk) bytes against a ceiling of exactly \(ceiling). \
        reaching a budget is not passing it, and a build that reclaimed here deletes a \
        transcript for bytes that were inside the budget all along:
        \(sealedBytesBreakdown(under: records))
        """)

        for (index, id) in (earlier + [last]).enumerated() {
            let page = try outputPage(from: exact, id: id, source: "stdout")
            #expect(page.state == "available", """
            run \(index) of four was reclaimed under a ceiling the sealed bytes exactly reach and \
            never pass: \(page.summary)
            """)
        }
        #expect(canaryIsAbsent)
    }

    @Test func `reclaiming stops at the ceiling rather than at the first thing under it`() throws {
        #expect(canaryIsAbsent)
        // The same boundary, one removal in. The ceiling IS what two of these
        // generations occupy — measured rather than guessed — so a third run
        // passes it, and taking the oldest brings the disk back to precisely the
        // ceiling. That is where the pass has to stop. A build whose loop
        // guarded `usage >= ceiling` goes round once more and takes the second
        // generation too: two transcripts lost where one was needed, the second
        // of them for bytes already inside the budget.
        let roomy = try station("boundary", lines: 1200, ceiling: 8_388_608)
        let earlier = try ranInOrder(2, to: "boundary", in: roomy,
                                     labelled: "filling the ceiling exactly")
        let sizes = earlier.map { bytesSealed(by: $0) }

        let uniform = sizes.count == 2 && sizes.allSatisfy { $0 > 0 && $0 == sizes[0] }
        #expect(uniform, """
        two runs of one worker under one configuration sealed \(sizes) bytes, so the third \
        cannot be predicted from them and the removal below cannot be made to land on the \
        ceiling:
        \(sealedBytesBreakdown(under: records))
        """)
        let ceiling = sealedBytesOnDisk(under: records)

        let exact = try station("boundary", lines: 1200, ceiling: ceiling)
        let last = try ranInOrder(1, to: "boundary", in: exact,
                                  labelled: "the run that passes the ceiling")[0]

        #expect(bytesSealed(by: last) == sizes[0], """
        the run that passes the ceiling sealed \(bytesSealed(by: last)) bytes against the \
        \(sizes[0]) each of its predecessors did, so removing the oldest cannot land the disk on \
        the ceiling and nothing below is about where the pass stops:
        \(sealedBytesBreakdown(under: records))
        """)

        let oldest = try outputPage(from: exact, id: earlier[0], source: "stdout")
        #expect(oldest.state == "purged", """
        the ceiling was passed and nothing was reclaimed at all, so there is no pass here to \
        stop: \(oldest.summary)
        """)

        let second = try outputPage(from: exact, id: earlier[1], source: "stdout")
        #expect(second.state == "available", """
        reclaiming the oldest generation took the sealed bytes back to exactly the ceiling and \
        the pass went round again. The second generation was inside the budget when it was \
        deleted, which makes the ceiling a rule that keeps taking after it has been satisfied: \
        \(second.summary)
        """)

        let newest = try outputPage(from: exact, id: last, source: "stdout")
        #expect(newest.state == "available", """
        the run that caused the ceiling to be exceeded is the one that must survive it: \
        \(newest.summary)
        """)

        let onDisk = sealedBytesOnDisk(under: records)
        #expect(onDisk == ceiling, """
        the sealed generations occupy \(onDisk) bytes against a ceiling of exactly \(ceiling). \
        one removal was enough to satisfy it, and anything beyond that is bytes reclaimed from \
        inside the budget:
        \(sealedBytesBreakdown(under: records))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a dispatch larger than the whole ceiling still gets one defined answer`() throws {
        // WHICH answer is a gap the design does not close — thrashing and a
        // total wipe are both wrong and neither is ruled out in writing. What
        // is not a gap is liveness: cowork answers, in the vocabulary it
        // published, and keeps serving. A build that looped reclaiming
        // generations that never make room would fail here by never returning.
        #expect(canaryIsAbsent)
        let environment = try station("oversized", lines: 4000, ceiling: 65_536)
        let identifiers = try ranInOrder(1, to: "oversized", in: environment)

        let page = try outputPage(from: environment, id: identifiers[0], source: "stdout")
        #expect(["available", "not_ready", "unavailable", "purged", "capture_disabled",
                 "legacy_not_captured"].contains(page.state ?? ""), """
        one dispatch bigger than the whole ceiling got an answer outside the published \
        vocabulary: \(page.summary)
        """)

        let after = try listedPage(from: environment)
        #expect(!after.isError, "the station stopped serving: \(after.raw.prefix(400))")
        #expect(after.identifiers.contains(identifiers[0]), """
        the dispatch is not in the listing, so enforcing the ceiling took the record with the \
        bytes: \(after.raw.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.purge.the_quota_is_the_only_thing_that_deletes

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

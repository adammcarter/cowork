//: @use-case:dispatch.purge.the_age_sweep_runs_before_the_quota
import Foundation
import Testing

/// The journey for `dispatch.purge.the_age_sweep_runs_before_the_quota`.
///
/// One sweep, two rules, and the order between them is decided rather than
/// incidental: **age first, so the quota only ever considers what age left
/// behind.** Nothing is then chosen twice, and no generation is deleted for a
/// reason that had already stopped being true.
///
/// The order is invisible while the two rules agree, and they usually do — the
/// oldest generation is normally also the first the quota would take. So this
/// journey builds the one arrangement where they disagree:
///
/// ```
///   sealed:  A (1st)   B (2nd)   C (3rd, PLANTED a day old)   D (4th)
///   ceiling: room for three of them
///
///   AGE FIRST     C goes on age → three remain → the quota has nothing to
///                 do → A SURVIVES
///   QUOTA FIRST   A goes as the oldest by seal order → three remain → then
///                 C goes on age → A IS GONE, and two were taken to free
///                 what one would have
/// ```
///
/// So A is the whole discriminator: it survives if and only if the age rule ran
/// first. C going either way proves nothing on its own.
@Suite
struct TheAgeSweepRunsBeforeTheQuotaJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `the quota reclaims nothing the age sweep already freed`() throws {
        #expect(canaryIsAbsent)
        // Each run seals about 77,000 bytes, so the ceiling is chosen in whole
        // generations and the arithmetic is stated rather than implied: three
        // fit under 270,000 and four do not.
        let ceiling = 270_000
        let environment = try stage.configured(
            stage.backend("both", running: try stage.script("both", agedWorker(lines: 1200)))
                + retentionAged("\(anHourOfAge)", sealed: ceiling))

        let early = try ranAged(3, to: "both", in: environment, labelled: "the early runs")
        let (first, middle, expired) = (early[0], early[1], early[2])
        #expect(sealedBytesOnDisk(under: records) <= ceiling, """
        the fixture is wrong: three generations already exceed the ceiling, so the quota has \
        work to do before the run that is meant to trigger it:
        \(sealedBytesBreakdown(under: records))
        """)

        // The NEWEST by seal order carries the oldest time. That is the whole
        // arrangement: the quota's first victim and the age rule's are now
        // different generations.
        try plantSealTime(of: expired, under: records, at: Date().addingTimeInterval(-86_400))

        let last = try ranAged(1, to: "both", in: environment, labelled: "the run that overflows")

        #expect(!hasGenerationOnDisk(expired, under: records), """
        the transcript sealed a day ago is still on the disk under an hour-long age, so nothing \
        swept on age at all: \(sealedBytesBreakdown(under: records))
        """)
        #expect(hasGenerationOnDisk(first, under: records), """
        the oldest generation by seal order was reclaimed even though removing the EXPIRED one \
        already took the root back under its ceiling. the quota chose a victim from a root the \
        age rule had not finished with, so two transcripts went where one was needed:
        \(sealedBytesBreakdown(under: records))
        """)
        #expect(hasGenerationOnDisk(middle, under: records),
                "\(sealedBytesBreakdown(under: records))")
        #expect(hasGenerationOnDisk(last[0], under: records),
                "\(sealedBytesBreakdown(under: records))")

        let onDisk = sealedBytesOnDisk(under: records)
        #expect(onDisk <= ceiling, """
        \(onDisk) bytes against a ceiling of \(ceiling). age running first may never leave the \
        quota unenforced:
        \(sealedBytesBreakdown(under: records))
        """)

        let survivor = try outputPage(from: environment, id: first, source: "stdout")
        #expect(survivor.state == "available", "\(survivor.summary)")
        let gone = try outputPage(from: environment, id: expired, source: "stdout")
        #expect(gone.state == "purged", "\(gone.summary)")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.purge.the_age_sweep_runs_before_the_quota

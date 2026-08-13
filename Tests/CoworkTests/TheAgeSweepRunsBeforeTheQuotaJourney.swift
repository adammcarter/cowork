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
///
/// **All four seals happen in ONE session, and that is load-bearing rather than
/// tidy.** The arrangement above only exists while four generations coexist, and
/// the ONE seal that has to choose between two rules is D's. Cowork also sweeps
/// on age at STARTUP, so an earlier shape of this journey — three runs, plant,
/// then a second session for the fourth — had C deleted by the second
/// handshake, before D was ever dispatched. Measured on that shape: the root
/// went from 231,747 bytes to 154,498 on the handshake alone, D's seal faced
/// three generations rather than four, `reclaim` returned at its own
/// `usage > ceiling` guard, and every assertion below passed without the quota
/// ever being asked anything. Swapping the two calls under test left it green,
/// and so did disabling the quota outright.
///
/// The premise assertions below exist so that can never happen quietly again:
/// they state the arithmetic the discriminator rests on — three under the
/// ceiling, four over it — against bytes measured on this run rather than
/// against the numbers in this comment.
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

        // What the root held with three sealed and the fourth not yet started,
        // and what it looked like — read at that moment because no later
        // reading can recover it once a rule has deleted something.
        var beforeTheLast = 0
        var beforeTheLastBreakdown = ""
        let ran = try ranAged(4, to: "both", in: environment, labelled: "the runs",
                              // The NEWEST by seal order is given the oldest
                              // time. That is the whole arrangement: the
                              // quota's first victim and the age rule's are now
                              // different generations.
                              beforeTheLast: { expiring in
                                  beforeTheLast = sealedBytesOnDisk(under: records)
                                  beforeTheLastBreakdown = sealedBytesBreakdown(under: records)
                                  try plantSealTime(of: expiring, under: records,
                                                    at: Date().addingTimeInterval(-86_400))
                              })
        let (first, middle, expired, last) = (ran[0], ran[1], ran[2], ran[3])

        // THE PREMISE, both halves of it. Three under the ceiling and four over
        // it is what makes D's seal the one moment where the two rules must be
        // asked in an order — and every assertion after this is vacuous without
        // it. `beforeTheLast` is the root the sealer measured, and `last`'s own
        // generation is the one it then published on top: their sum is the usage
        // `reclaim` was handed, exactly, rather than an estimate of it.
        #expect(beforeTheLast <= ceiling, """
        the fixture is wrong: three generations already occupy \(beforeTheLast) bytes against a \
        ceiling of \(ceiling), so the quota had work to do before the run that is meant to \
        trigger it:
        \(beforeTheLastBreakdown)
        """)
        let allFour = beforeTheLast + sealedBytes(of: last, under: records)
        #expect(allFour > ceiling, """
        the fixture is wrong: four generations occupy \(allFour) bytes and the ceiling is \
        \(ceiling), so the last seal never took the root over it and the quota was never asked \
        to choose anything. Nothing below this line can tell the two rules apart while that is \
        true — put the worker's output, the run count or the ceiling back into a shape where \
        four generations breach it.
        three on the disk when the last run was dispatched (\(beforeTheLast) bytes):
        \(beforeTheLastBreakdown)
        and after it:
        \(sealedBytesBreakdown(under: records))
        """)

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
        #expect(hasGenerationOnDisk(last, under: records),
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

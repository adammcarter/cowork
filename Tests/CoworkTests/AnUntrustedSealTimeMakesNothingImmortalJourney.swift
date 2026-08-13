//: @use-case:dispatch.purge.an_untrusted_seal_time_makes_nothing_immortal
import Foundation
import Testing

/// The journey for `dispatch.purge.an_untrusted_seal_time_makes_nothing_immortal`.
///
/// "Choose the oldest" needs a clock, and the only clock in reach today belongs
/// to the filesystem: `DispatchRecord` carries no time at all and `DispatchID`
/// is a random UUID, so nothing cowork wrote down says when a generation was
/// sealed. A filesystem time is a number anybody can write:
///
/// ```
///   clock skew         a machine that corrected itself mid-run
///   a restored backup  every stamp is the restore's, or none of them are
///   `touch`            one command, and any generation is the youngest
///                      or the oldest on the disk
/// ```
///
/// A far-future stamp must not buy a generation immortality, and an epoch stamp
/// must not make it the first thing thrown away while genuinely older
/// generations sit beside it. Both arms are satisfiable in one way: cowork
/// records its own ordering at seal and reclaims on that, rather than reading a
/// number back off the disk and trusting it.
@Suite
struct AnUntrustedSealTimeMakesNothingImmortalJourney {
    private let stage: JourneyStage
    private let records: URL

    /// Year 3000, and the epoch. Neither is a time a generation sealed a moment
    /// ago can honestly carry.
    private let farFuture = Date(timeIntervalSince1970: 32_503_680_000)
    private let epoch = Date(timeIntervalSince1970: 0)

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// Each run seals about 77,000 bytes, so a ceiling is chosen in whole
    /// generations and the arithmetic is stated rather than implied.
    private func station(_ name: String, ceiling: Int) throws -> [String: String] {
        try stage.configured(
            stage.backend(name, running: try stage.script(name, noisyWorker(lines: 1200)))
                + sealedCeiling(ceiling))
    }

    private func page(_ id: String, in environment: [String: String]) throws -> OutputPage {
        try outputPage(from: environment, id: id, source: "stdout")
    }

    /// The key a manifest records its seal ORDER under.
    ///
    /// One spelling, said out loud for the reason `sealTimeKey` is: a journey
    /// removing a field under a name the quota does not read would prove nothing
    /// about the quota.
    private let sealOrderKey = "sequence"

    /// Take a generation's manifest back to one recording no seal order at all —
    /// what a build that never counted them wrote, and what a backup restored
    /// from one still says.
    ///
    /// The version and the seal time are deliberately left exactly as they are.
    /// The AGE rule judges a manifest by those two, so moving either would give
    /// this generation a different answer from the age rule as well, and the
    /// quota would no longer be the only thing that could have removed it.
    private func plantNoSealOrder(of id: String) throws {
        try rewriteManifest(of: id, under: records) { manifest in
            manifest.removeValue(forKey: sealOrderKey)
        }
    }

    @Test func `a far future stamp does not buy a generation immortality`() throws {
        #expect(canaryIsAbsent)
        // Room for exactly one generation, so the second run forces a choice
        // and there is only one honest answer to it.
        let ceiling = 100_000
        let environment = try station("future", ceiling: ceiling)

        let first = try ranInOrder(1, to: "future", in: environment, labelled: "the elder run")[0]
        try stampGeneration(of: first, under: records, at: farFuture)

        let second = try ranInOrder(1, to: "future", in: environment,
                                    labelled: "the run that overflows")[0]

        let newest = try page(second, in: environment)
        #expect(newest.state == "available", """
        the run that has just finished was thrown away in favour of one stamped with the year \
        3000. a number on the disk decided which transcript a caller gets: \(newest.summary)
        """)

        let stamped = try page(first, in: environment)
        #expect(stamped.state == "purged", """
        a generation stamped with a far-future time outlived the ceiling. one `touch` is then \
        all it takes to pin a share of the disk for ever: \(stamped.summary)
        """)

        let onDisk = sealedBytesOnDisk(under: records)
        #expect(onDisk <= ceiling, """
        \(onDisk) bytes against a ceiling of \(ceiling):
        \(sealedBytesBreakdown(under: records))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `an epoch stamp does not make a generation the first victim`() throws {
        // Room for two generations, so the third run reclaims exactly one and
        // the question is only WHICH. The genuinely oldest is the first run;
        // the middle one merely says it is older than the epoch allows.
        let ceiling = 180_000
        let environment = try station("epoch", ceiling: ceiling)

        let eldest = try ranInOrder(1, to: "epoch", in: environment, labelled: "the eldest run")[0]
        let stamped = try ranInOrder(1, to: "epoch", in: environment,
                                     labelled: "the stamped run")[0]
        try stampGeneration(of: stamped, under: records, at: epoch)
        _ = try ranInOrder(1, to: "epoch", in: environment, labelled: "the run that overflows")

        let victim = try page(stamped, in: environment)
        #expect(victim.state == "available", """
        the generation carrying a nonsense time was reclaimed ahead of one genuinely older \
        than it. a stamp anybody can write decided what survives: \(victim.summary)
        """)

        let genuine = try page(eldest, in: environment)
        #expect(genuine.state == "purged", """
        the genuinely oldest generation survived while the ceiling was exceeded: \
        \(genuine.summary)
        """)
    }

    @Test func `a generation recording no order at all goes before every generation that has one`()
        throws
    {
        // The other way a generation can be untrustworthy about its own age, and
        // the one the ORDER has to answer: a manifest that records no seal order
        // whatsoever. A build wrote it before the counter existed, so it was
        // sealed before everything that carries a number — an absent order is
        // not a late position and it is not a zero either, it is the fact that
        // this generation predates every generation cowork can place.
        //
        // Room for two, so the third run reclaims exactly one and the only
        // question is WHICH. A build that read absence as "reclaim it last"
        // keeps the unplaceable generation for ever and takes a genuinely
        // ordered one instead, which is immortality bought by omission — the
        // same purchase the far-future stamp above must not be able to make.
        let ceiling = 180_000
        let environment = try station("orderless", ceiling: ceiling)

        let ordered = try ranInOrder(1, to: "orderless", in: environment,
                                     labelled: "the ordered run")[0]
        let orderless = try ranInOrder(1, to: "orderless", in: environment,
                                       labelled: "the run whose order is removed")[0]
        try plantNoSealOrder(of: orderless)
        _ = try ranInOrder(1, to: "orderless", in: environment,
                           labelled: "the run that overflows")

        let victim = try page(orderless, in: environment)
        #expect(victim.state == "purged", """
        the generation carrying no seal order at all outlived one cowork can place in its own \
        ordering. A generation sealed before the counter existed is older than everything \
        carrying a number, and reading its absence as a late position is how a transcript \
        becomes immortal by leaving a field out: \(victim.summary)
        """)

        let survivor = try page(ordered, in: environment)
        #expect(survivor.state == "available", """
        the earliest generation cowork can ORDER was reclaimed while one it cannot order at all \
        sat beside it: \(survivor.summary)
        """)

        let onDisk = sealedBytesOnDisk(under: records)
        #expect(onDisk <= ceiling, """
        \(onDisk) bytes against a ceiling of \(ceiling):
        \(sealedBytesBreakdown(under: records))
        """)
    }
}
//: @use-case:end dispatch.purge.an_untrusted_seal_time_makes_nothing_immortal

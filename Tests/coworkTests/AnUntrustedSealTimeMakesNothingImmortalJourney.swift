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
}
//: @use-case:end dispatch.purge.an_untrusted_seal_time_makes_nothing_immortal

//: @use-case:dispatch.purge.a_continuation_into_purged_bytes_ends_honestly
import Foundation
import Testing

/// The journey for `dispatch.purge.a_continuation_into_purged_bytes_ends_honestly`.
///
/// Sealing removes the hard half of paging — an immutable generation cannot
/// have a ceiling moved underneath a reader. Purge is the other half arriving:
/// an immutable generation is not an IMMORTAL one, and now cowork itself is the
/// thing that takes it away.
///
/// ```
///   page one served ────► cursor issued ────► ceiling exceeded
///                                                    │
///                                              generation reclaimed
///                                                    │
///   caller resumes ──────────────────────────────────┘
///
///   the one answer that must never come back:  nothing, and no cursor
///                                              — which reads as "you have
///                                                read it all"
/// ```
///
/// The caller acts on that. Told the traversal ended, they stop; told the bytes
/// were reclaimed, they know there was more and that looking for it is
/// pointless. Only one of those is true.
@Suite
struct AContinuationIntoPurgedBytesEndsHonestlyJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    private func station(_ name: String) throws -> [String: String] {
        try stage.configured(
            stage.backend(name, running: try stage.script(name, noisyWorker(lines: 1200)))
                + sealedCeiling(262_144))
    }

    @Test func `a continuation into a reclaimed generation reports the loss`() throws {
        #expect(canaryIsAbsent)
        let environment = try station("paged")
        let early = try ranInOrder(2, to: "paged", in: environment, labelled: "the early runs")
        let oldest = early[0]

        // A small page, so one call cannot carry the whole channel and the
        // continuation is a real position rather than a formality.
        let first = try outputPage(from: environment, id: oldest, source: "stdout", maxBytes: 4096)
        #expect(first.state == "available", "\(first.summary)")
        let cursor = try #require(first.cursor, "one page held it all: \(first.summary)")
        let generation = try #require(first.generation, "\(first.summary)")

        // THE CONTROL, and without it nothing below means anything. Every
        // assertion in this suite is about a resume that comes back `purged`,
        // and both tests DELETE the generation before resuming — so the answer
        // is the same whichever way the generation comparison goes, and a build
        // that refused EVERY continuation satisfies the whole file. Resuming
        // once here, while the generation is still on the disk, is what makes
        // the `purged` below attributable to the purge.
        let served = try outputPage(from: environment, id: oldest, source: "stdout", after: cursor)
        #expect(served.state == "available", """
        a continuation into a generation that is still on the disk was refused, so the `purged` \
        answers below are not evidence of a purge — this build cannot resume at all: \
        \(served.summary)
        """)
        #expect(served.generation == generation, """
        the continuation was served out of a different generation than the one it named: \
        \(served.summary)
        """)
        #expect(served.bytes?.isEmpty == false, """
        an `available` page carrying no bytes is not a served continuation: \(served.summary)
        """)

        _ = try ranInOrder(2, to: "paged", in: environment, labelled: "the runs that overflow")
        #expect(!hasGenerationOnDisk(oldest, under: records), """
        the generation the ceiling should have reclaimed is still on the disk, so the resume \
        below proves nothing:
        \(sealedBytesBreakdown(under: records))
        """)

        let resumed = try outputPage(from: environment, id: oldest, source: "stdout", after: cursor)
        #expect(resumed.state == "purged", """
        a continuation was honoured against a generation the ceiling took away: \
        \(resumed.summary)
        """)
        #expect(resumed.reason == "generation_deleted", """
        an administrative loss, in those words — answering like the end of a traversal would \
        tell a caller they had read everything: \(resumed.summary)
        """)
        #expect(resumed.bytes == nil, "bytes came back from a reclaimed generation")
        #expect(resumed.cursor == nil, """
        a further continuation into bytes that are gone: \(resumed.summary)
        """)
        #expect(resumed.generation == nil || resumed.generation == generation, """
        the answer names a generation that is not the one the caller was reading: \
        \(resumed.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a continuation is never followed into a generation that replaced it`() throws {
        // The failure a generation-bound token exists to prevent, and the
        // reason it cannot be softened to a warning: two generations of the
        // same worker's output are the same shape and the same length, so
        // nothing but the token can tell a caller they are reading somebody
        // else's bytes at their old offset.
        let environment = try station("replaced")
        let early = try ranInOrder(2, to: "replaced", in: environment, labelled: "the early runs")
        let oldest = early[0]

        let first = try outputPage(from: environment, id: oldest, source: "stdout", maxBytes: 4096)
        let cursor = try #require(first.cursor, "\(first.summary)")
        let wanted = try #require(first.generation, "\(first.summary)")

        _ = try ranInOrder(2, to: "replaced", in: environment, labelled: "the runs that overflow")

        let resumed = try outputPage(from: environment, id: oldest, source: "stdout", after: cursor)
        #expect(resumed.state != "available", """
        a page came back for a dispatch whose generation the ceiling reclaimed: \(resumed.summary)
        """)
        if let served = resumed.generation {
            #expect(served == wanted, """
            the resume was served out of \(served) when the caller was reading \(wanted): \
            \(resumed.summary)
            """)
        }
    }
}
//: @use-case:end dispatch.purge.a_continuation_into_purged_bytes_ends_honestly

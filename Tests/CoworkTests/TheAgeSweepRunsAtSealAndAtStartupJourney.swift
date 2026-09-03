//: @use-case:dispatch.purge.the_age_sweep_runs_at_seal_and_at_startup
import Foundation
import Testing

/// The journey for `dispatch.purge.the_age_sweep_runs_at_seal_and_at_startup`.
///
/// **There is no deadline, and that is said rather than implied.** Nothing in
/// cowork wakes up at midnight; the sweep runs when work happens, and a records
/// root nobody touches never expires. So there are exactly two moments, and a
/// build that had only one of them would be a build whose age rule a user could
/// never predict:
///
/// ```
///   AT SEAL      a generation was just written, so the root is being
///                measured anyway. this is the moment the quota already uses.
///   AT STARTUP   a machine that came back after a fortnight off has a root
///                full of expired transcripts and no seal coming.
/// ```
///
/// Each arm is proven by removing the other. The seal arm runs BOTH dispatches
/// inside one session, so no second process ever starts and only a seal can
/// have swept. The startup arm seals nothing at all in the process it starts.
///
/// The seal arm is also the only place a REAL seal time is put to work: it does
/// not plant anything, so a build that wrote the field and never read it — or
/// read it and never wrote it — fails here.
@Suite
struct TheAgeSweepRunsAtSealAndAtStartupJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `a seal sweeps a transcript already past its age`() throws {
        #expect(canaryIsAbsent)
        // A one-second age and a worker that waits three, so the second seal
        // happens on a root whose first generation is genuinely expired — by
        // the machine's own clock, against a time cowork itself recorded.
        let brisk = try stage.script("brisk", agedWorker(lines: 200))
        let slow = try stage.script("slow", "sleep 3\n" + agedWorker(lines: 200))
        let environment = try stage.configured(
            stage.backend("brisk", running: brisk)
                + stage.backend("slow", running: slow)
                + retentionAged("1"))

        // One session, two dispatches. Nothing else starts, so the only sweep
        // that can have happened after the first seal is the second seal's.
        let ran = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 10, "dispatch_start", ["intent": "a journey dispatch", "task": "TTL JOURNEY: the run that expires",
                                              "backend": "brisk", "workspace": NSNull()]) },
            { replies in .call(id: 11, "dispatch_wait", ["id": identifier(replies[10]),
                                                "timeout_seconds": 60]) },
            { _ in .call(id: 12, "dispatch_start", ["intent": "a journey dispatch", "task": "TTL JOURNEY: the run that seals late",
                                              "backend": "slow", "workspace": NSNull()]) },
            { replies in .call(id: 13, "dispatch_wait", ["id": identifier(replies[12]),
                                                "timeout_seconds": 60]) },
        ], environment: environment)

        // No identifier means no dispatch and no transcript to age. The usual
        // cause is the configuration naming `retention.ttl_seconds`, which this
        // build's closed schema refuses the whole file for.
        let first = try #require(fact("id", in: ran.replies[10]?.text ?? ""), """
        cowork returned no identifier for the first dispatch, so this journey never got a \
        sealed transcript to expire.
        """)
        let second = try #require(fact("id", in: ran.replies[12]?.text ?? ""), """
        cowork returned no identifier for the second dispatch, so no seal ever ran the sweep.
        """)

        #expect(!hasGenerationOnDisk(first, under: records), """
        a transcript more than a second past a one-second age survived the seal that came \
        after it. the sweep runs when work happens, and a seal is the work:
        \(sealedBytesBreakdown(under: records))
        """)
        #expect(hasGenerationOnDisk(second, under: records), """
        the generation whose seal ran the sweep was taken by it:
        \(sealedBytesBreakdown(under: records))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a startup sweeps a transcript already past its age`() throws {
        #expect(canaryIsAbsent)
        let environment = try stage.configured(
            stage.backend("resting", running: try stage.script("resting", agedWorker(lines: 200)))
                + retentionAged("\(anHourOfAge)"))
        let ran = try ranAged(1, to: "resting", in: environment, labelled: "the run left behind")
        try plantSealTime(of: ran[0], under: records, at: Date().addingTimeInterval(-86_400))
        #expect(hasGenerationOnDisk(ran[0], under: records),
                "the fixture is wrong: there is nothing on the disk to expire")

        // A whole cowork process that starts, is greeted, and leaves. It seals
        // nothing, serves no page and reclaims no ceiling, so a generation that
        // goes here went because cowork swept on the way up.
        try startedAndLeft(environment)

        #expect(!hasGenerationOnDisk(ran[0], under: records), """
        a machine came back to a root of expired transcripts and kept every one of them. \
        nothing here wakes up on a schedule, so a startup that does not sweep means a root \
        nobody dispatches into never expires at all:
        \(sealedBytesBreakdown(under: records))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.purge.the_age_sweep_runs_at_seal_and_at_startup

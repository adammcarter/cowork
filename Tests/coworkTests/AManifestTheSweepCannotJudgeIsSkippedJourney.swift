//: @use-case:dispatch.purge.a_manifest_the_sweep_cannot_judge_is_skipped
import Foundation
import Testing

/// The journey for `dispatch.purge.a_manifest_the_sweep_cannot_judge_is_skipped`.
///
/// Three ways a generation is skipped, each SKIPPED rather than guessed at:
///
/// ```
///   no timestamp      a manifest older than version 3 — nothing to compare
///   a newer manifest  version > 3, whose field may not mean the same thing
///   a nonsense time   in the future, or before cowork v2 existed
/// ```
///
/// Every one of them has a plausible wrong answer, and every wrong answer is a
/// deletion: an absent time read as the epoch makes every old manifest
/// instantly expired; a version 4 field read as though it were version 3's
/// deletes on a meaning cowork does not know; a future time subtracted the
/// wrong way round expires immediately. Skipping costs a root some bytes it
/// might have reclaimed. Guessing costs a user their transcript, and the worst
/// realistic failure here was chosen to be the first one.
///
/// **The control is the whole test.** Each arm runs an ordinary dispatch beside
/// the planted one and puts a plain, judgeable, day-old time on it. If that one
/// survives, no sweep happened and the arm has proven nothing at all — which is
/// exactly how a suite about skipping passes on a build with no age rule in it.
@Suite
struct AManifestTheSweepCannotJudgeIsSkippedJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// What a planted manifest says about when it was sealed.
    enum PlantedTime: Sendable {
        /// No `sealed_at_unix_seconds` at all.
        case none
        /// So many seconds from now — negative for the past.
        case fromNow(Int)
        /// A whole number of seconds since the Unix epoch, written out.
        case unixSeconds(Int)
    }

    struct Unjudgeable: Sendable, CustomStringConvertible {
        let name: String
        let version: Int
        let time: PlantedTime
        var description: String { name }
    }

    @Test(arguments: [
        // Nothing to compare. The build that sealed it recorded no time, and
        // that is a fact about the build rather than damage.
        Unjudgeable(name: "a manifest from before seal times existed", version: 2, time: .none),
        // A field whose meaning cowork does not know. A version this build has
        // never heard of may spell the same key and mean something else by it,
        // and a build that read it anyway would delete on a guess.
        Unjudgeable(name: "a manifest newer than this build", version: 4,
                    time: .fromNow(-86_400)),
        // A time no generation on this disk can honestly carry. Something is
        // wrong with a clock, and cowork cannot tell which end.
        Unjudgeable(name: "a seal time a year in the future", version: 3,
                    time: .fromNow(31_536_000)),
        // Older than the thing that would have written it.
        Unjudgeable(name: "a seal time at the unix epoch", version: 3, time: .unixSeconds(0)),
        Unjudgeable(name: "a seal time from years before cowork v2 existed", version: 3,
                    time: .unixSeconds(1_420_070_400)),
    ])
    func `a manifest the sweep cannot judge keeps its transcript`(_ arm: Unjudgeable) throws {
        #expect(canaryIsAbsent)
        let environment = try stage.configured(
            stage.backend("mixed", running: try stage.script("mixed", agedWorker(lines: 400)))
                + retentionAged("\(anHourOfAge)"))

        let early = try ranAged(2, to: "mixed", in: environment, labelled: "the early runs")
        let judgeable = early[0], planted = early[1]

        // The control: an ordinary manifest, a day old, plainly past an
        // hour-long age. Its removal is what says a sweep ran at all.
        try plantSealTime(of: judgeable, under: records, at: Date().addingTimeInterval(-86_400))

        switch arm.time {
        case .none:
            try plantNoSealTime(of: planted, under: records, version: arm.version)
        case let .fromNow(offset):
            try plantSealTime(of: planted, under: records,
                              at: Date().addingTimeInterval(TimeInterval(offset)),
                              version: arm.version)
        case let .unixSeconds(seconds):
            try plantSealTime(of: planted, under: records,
                              at: Date(timeIntervalSince1970: TimeInterval(seconds)),
                              version: arm.version)
        }

        _ = try ranAged(1, to: "mixed", in: environment, labelled: "the run that sweeps")

        #expect(!hasGenerationOnDisk(judgeable, under: records), """
        the control transcript — an ordinary version \(versionWithASealTime) manifest, sealed a \
        day ago, under an hour-long age — is still on the disk. no sweep happened, so this arm \
        has said nothing about \(arm.name):
        \(sealedBytesBreakdown(under: records))
        """)
        #expect(hasGenerationOnDisk(planted, under: records), """
        \(arm.name) was deleted. the sweep judged a manifest it cannot judge, which is a \
        transcript lost to a guess about a field cowork did not write:
        \(sealedBytesBreakdown(under: records))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.purge.a_manifest_the_sweep_cannot_judge_is_skipped

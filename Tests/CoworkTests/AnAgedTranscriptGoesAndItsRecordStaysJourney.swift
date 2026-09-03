//: @use-case:dispatch.purge.a_transcript_past_its_age_is_deleted_and_its_record_stays
import Foundation
import Testing

/// The journey for
/// `dispatch.purge.a_transcript_past_its_age_is_deleted_and_its_record_stays`.
///
/// The sweep that already enforces the disk quota gains a second reason to
/// delete, and the reach of the two is identical:
///
/// ```
///   WHAT GOES     the sealed generation. the transcript, and only it.
///   WHAT STAYS    what the dispatch was, when it ran, which backend took it,
///                 and how it ended — for ever.
///   WHAT CHANGES  `output`, and nothing else, in the words it already uses
///                 when the quota reclaims something: purged /
///                 generation_deleted.
/// ```
///
/// Both arms matter and only together. A build that deleted nothing passes the
/// second arm alone; a build that deleted everything passes the first. The
/// transcript that is still young is what holds the two apart.
///
/// **The age is planted rather than waited out.** Ninety days is the shipped
/// default and no journey can sit through it; shortening the rule to make one
/// runnable would prove a rule nobody ships. So the seal time is written into
/// the manifest and the age stays an hour, which nothing here reaches by
/// running slowly.
@Suite
struct AnAgedTranscriptGoesAndItsRecordStaysJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    /// A backend under an hour-long age and a ceiling far larger than anything
    /// these workers produce, so every deletion this suite sees is the age
    /// rule's and never the quota's.
    private func station(_ name: String) throws -> [String: String] {
        try stage.configured(
            stage.backend(name, running: try stage.script(name, agedWorker(lines: 400)))
                + retentionAged("\(anHourOfAge)"))
    }

    private func status(_ id: String, in environment: [String: String]) throws -> String {
        let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                              environment: environment)
        return replies[2]?.text ?? ""
    }

    // The private `field(_:of:)` that used to sit here is gone, and its call
    // sites now use the shared `field(_:in:)`. It was a third spelling of the
    // same reader and, like the shared one before it was cut, it scanned the
    // transcript too — so a worker printing `state: ` or `verdict: ` onto its
    // own stdout could answer a question about the record. Worse here than
    // anywhere: this journey compares one key BEFORE and AFTER a sweep takes the
    // transcript away, so a forged value would be read before and gone after,
    // and the difference would read as the sweep having damaged the record.

    private let aDayAgo = Date().addingTimeInterval(-86_400)
    private let aMinuteAgo = Date().addingTimeInterval(-60)

    @Test func `a transcript past its age is gone and output says so`() throws {
        #expect(canaryIsAbsent)
        let environment = try station("aged")
        let early = try ranAged(2, to: "aged", in: environment, labelled: "the early runs")
        try plantSealTime(of: early[0], under: records, at: aDayAgo)

        let later = try ranAged(1, to: "aged", in: environment, labelled: "the run that sweeps")

        let expired = try outputPage(from: environment, id: early[0], source: "stdout")
        #expect(expired.state == "purged", """
        a transcript sealed a day ago is still readable under an hour-long age, so nothing is \
        enforcing `ttl_seconds` and a records root grows for ever: \(expired.summary)
        """)
        #expect(expired.reason == "generation_deleted", """
        the loss came back under a word of its own. an age deletion and a quota deletion take \
        the same thing for a different reason, and a caller has nothing to do differently \
        about either: \(expired.summary)
        """)
        #expect(expired.bytes == nil, "bytes came back from a generation the age rule removed")

        let young = try outputPage(from: environment, id: early[1], source: "stdout")
        #expect(young.state == "available", """
        a transcript sealed moments ago went with the expired one. an age rule that deletes \
        what is not old is a scheduled way of losing evidence: \(young.summary)
        """)
        let newest = try outputPage(from: environment, id: later[0], source: "stdout")
        #expect(newest.state == "available", """
        the run that triggered the sweep did not survive it: \(newest.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a transcript younger than its age is untouched`() throws {
        // The arm that keeps this row from passing on a build that simply
        // deletes. A minute is comfortably inside an hour, and the manifest
        // says so in the same field the expired one was judged by — so the only
        // difference between the two is the number.
        #expect(canaryIsAbsent)
        let environment = try station("young")
        let early = try ranAged(2, to: "young", in: environment, labelled: "the early runs")
        try plantSealTime(of: early[0], under: records, at: aMinuteAgo)

        _ = try ranAged(1, to: "young", in: environment, labelled: "the run that sweeps")

        let page = try outputPage(from: environment, id: early[0], source: "stdout")
        #expect(page.state == "available", """
        a transcript a minute old was deleted under an hour-long age: \(page.summary)
        """)
        #expect(hasGenerationOnDisk(early[0], under: records), """
        the generation is gone from the disk:
        \(sealedBytesBreakdown(under: records))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `an expired transcript keeps its record its state and its verdict`() throws {
        #expect(canaryIsAbsent)
        let environment = try station("history")
        let early = try ranAged(2, to: "history", in: environment, labelled: "the early runs")
        let expired = early[0]

        let before = try status(expired, in: environment)
        #expect(field("state", in: before) == "succeeded", "\(before.prefix(400))")
        let verdictBefore = try #require(field("verdict", in: before), "\(before.prefix(400))")
        let listedBefore = try #require(try listedPage(from: environment).row(expired),
                                        "the run is not listed even before anything expires")

        try plantSealTime(of: expired, under: records, at: aDayAgo)
        _ = try ranAged(1, to: "history", in: environment, labelled: "the run that sweeps")

        let page = try outputPage(from: environment, id: expired, source: "stdout")
        #expect(page.state == "purged", """
        nothing expired, so there is no aged dispatch for the rest of this row to be about: \
        \(page.summary)
        """)

        let after = try status(expired, in: environment)
        #expect(field("state", in: after) == "succeeded", """
        the dispatch's own ending changed when its transcript expired. a transcript and an \
        outcome are two planes and the age rule may only reach one of them: \(after.prefix(400))
        """)
        #expect(field("verdict", in: after) == verdictBefore, """
        the verdict was \(verdictBefore) before the sweep and \
        \(field("verdict", in: after) ?? "absent") after it: \(after.prefix(400))
        """)
        #expect(FileManager.default.fileExists(
            atPath: recordFile(of: expired, under: records).path), """
        the record was deleted with the transcript. what a dispatch was and how it ended \
        survives for ever; only the transcript is in the sweep's reach.
        """)

        let listing = try listedPage(from: environment)
        let listedAfter = try #require(listing.row(expired), """
        a dispatch vanished from `list` when its transcript expired, so an age rule became a \
        way of erasing history: \(listing.raw.prefix(500))
        """)
        #expect(listedAfter.fields["state"] == listedBefore.fields["state"],
                "\(listing.raw.prefix(500))")
        #expect(listedAfter.fields["verdict"] == listedBefore.fields["verdict"],
                "\(listing.raw.prefix(500))")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.purge.a_transcript_past_its_age_is_deleted_and_its_record_stays

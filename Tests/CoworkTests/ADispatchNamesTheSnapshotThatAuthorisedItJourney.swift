//: @use-case:dispatch.configuration.a_dispatch_names_the_snapshot_that_authorised_it
import Foundation
import Testing

/// The journey for
/// `dispatch.configuration.a_dispatch_names_the_snapshot_that_authorised_it`.
///
/// A caller reading a finished dispatch can ask which configuration snapshot
/// admitted it, and compare that with the snapshot the server is holding now.
///
/// ADR 005 clause 8: *"Dispatches retain the snapshot evidence needed for later
/// explanation."* Today the evidence exists everywhere except on the dispatch.
/// `capabilities` opens with `configuration-snapshot-revision:` and so does
/// `hands`; `status` says nothing, so the one question the word exists to answer
/// — *was this dispatch admitted under the file I am looking at?* — has no
/// answer at all.
///
/// ```
///   capabilities   configuration-snapshot-revision: cw-snapshot-1-<digest>
///   hands          configuration-snapshot-revision: cw-snapshot-1-<digest>
///   status         ← this row
/// ```
///
/// **The same key, deliberately.** A second spelling would make a caller
/// translate before it could compare, and a comparison that needs a translation
/// is one somebody will get wrong once.
///
/// **And the value is FROZEN at admission, not derived when the record is
/// read.** That is the whole difference between evidence and a restatement of
/// the present: a build that answered with today's revision would agree with
/// `capabilities` in every test that never changes the file, and would report
/// the wrong snapshot in exactly the case the row exists for.
@Suite
struct ADispatchNamesTheSnapshotThatAuthorisedItJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The key both `capabilities` and `hands` already use. Written once so this
    /// journey cannot drift into a second spelling of one fact.
    private let revisionKey = "configuration-snapshot-revision"

    private let subject = "SNAPSHOT JOURNEY"

    private func talker(_ name: String) throws -> String {
        try stage.script(name, "printf '%s\\n' '\(subject): spoke'")
    }

    @Test func `names the same snapshot the server that admitted it was holding`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try stage.configured(
            stage.backend("agent", running: try talker("talker")))

        let run = try dispatchedAndSettled(task: "\(subject): the work", backend: "agent",
                                           in: environment)
        let answered = try capabilityAnswer(from: environment).snapshotRevision
        let served = try #require(answered, """
            the server served no revision at all, so there is nothing for a record to agree with
            """)
        let recorded = fact(revisionKey, in: run.status)

        #expect(recorded != nil, """
            the dispatch names no configuration snapshot. ADR 005 clause 8 says a dispatch \
            retains the snapshot evidence needed for later explanation, and the digest already \
            exists and is already served on `capabilities` — a caller simply cannot ask which \
            one authorised THIS work: \(run.status)
            """)
        #expect(recorded == served, """
            the dispatch names a different snapshot from the one the same configuration serves. \
            One derivation, one word: two answers from one file disagreeing about which snapshot \
            it is would make the comparison the word exists for meaningless. Recorded \
            `\(recorded ?? "nothing")`, served `\(served)`
            """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `gives two differently configured servers two different revisions`() throws {
        // THE ANTI-CONSTANT ARM, and it is the one that matters. A test that
        // only checks the key is present passes against a hard-coded string, and
        // a caller comparing a dispatch against the snapshot it is holding would
        // be told they match for ever.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let elsewhere = try JourneyStage()
        let here = try stage.configured(stage.backend("agent", running: try talker("here")))
        let there = try elsewhere.configured(elsewhere.backend(
            "helper", running: try elsewhere.script("there", "printf '%s\\n' '\(subject): spoke'")))

        let first = try dispatchedAndSettled(task: "\(subject): here", backend: "agent",
                                             in: here)
        let second = try dispatchedAndSettled(task: "\(subject): there", backend: "helper",
                                              in: there)
        let one = fact(revisionKey, in: first.status)
        let other = fact(revisionKey, in: second.status)

        #expect(one != nil && other != nil, """
            one of the two dispatches named no snapshot, so nothing here is about identity: \
            \(one ?? "nothing") and \(other ?? "nothing")
            """)
        #expect(one != other, """
            two dispatches admitted under two different configurations claim the same snapshot, \
            `\(one ?? "nothing")`. A word that does not move with the file is a constant wearing \
            a digest's clothes.
            """)
        let servedHere = try capabilityAnswer(from: here).snapshotRevision
        let servedThere = try capabilityAnswer(from: there).snapshotRevision
        #expect(one == servedHere && other == servedThere, """
            and each names ITS OWN server's revision rather than the other's — two values that \
            merely differ would also be satisfied by a build that swapped them: \
            \(one ?? "nothing") / \(other ?? "nothing")
            """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `keeps naming the snapshot it was admitted under after the file changes`() throws {
        // THE CASE THE ROW EXISTS FOR, and the one that separates evidence from
        // a restatement of the present. The dispatch is admitted, the user then
        // edits their configuration, and the record must still name what
        // authorised it — while the same server now reports a different
        // revision. A build that derived the line from the configuration it is
        // holding passes every arm above and fails exactly here.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let worker = try talker("frozen")
        let environment = try stage.configured(stage.backend("agent", running: worker))

        let run = try dispatchedAndSettled(task: "\(subject): admitted early", backend: "agent",
                                           in: environment)
        let atAdmission = fact(revisionKey, in: run.status)

        // The same path, rewritten. The row the record names survives, so the
        // change is to the SNAPSHOT and not to whether this dispatch can still
        // be read at all.
        _ = try stage.configured(stage.backend("agent", running: worker)
            + stage.backend("added-later", running: worker))
        let readAgain = try statusOf(run.id, in: environment)
        let afterwards = fact(revisionKey, in: readAgain)
        let answeredNow = try capabilityAnswer(from: environment).snapshotRevision
        let nowServed = try #require(answeredNow,
                                     "the edited file was refused, so this arm compares nothing")

        #expect(atAdmission != nil, "the dispatch named no snapshot to begin with: \(run.status)")
        #expect(afterwards == atAdmission, """
            the record's snapshot moved when the user edited their file. It is frozen evidence \
            about an admission that already happened, not a report of what the server is holding \
            — and a record that re-derives it answers "was this admitted under the file I am \
            looking at" with "yes" for ever: was `\(atAdmission ?? "nothing")`, now \
            `\(afterwards ?? "nothing")`
            """)
        #expect(afterwards != nowServed, """
            and the server now serves a DIFFERENT revision, or the fixture changed nothing the \
            digest is derived from and the arm above proved nothing: record \
            `\(afterwards ?? "nothing")`, served `\(nowServed)`
            """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.configuration.a_dispatch_names_the_snapshot_that_authorised_it

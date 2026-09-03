//: @use-case:dispatch.enumeration.listing_a_live_owners_work_disturbs_nothing
import Foundation
import Testing

/// The journey for
/// `dispatch.enumeration.listing_a_live_owners_work_disturbs_nothing`.
///
/// Two ADR clauses bind `list` directly and neither had anything behind it.
/// Clause 7 of ADR 016 says `status`, `output`, `wait` and `list` are
/// READ-ONLY. Clause 15 of ADR 018 says a record whose owner is alive is
/// nobody else's — readable, and not settleable, cancellable or reconcilable by
/// anyone who has not taken that owner's lease.
///
/// Every other journey in this deliverable terminates the writer before it
/// lists, and every planted fixture leaves `owner` unwritten so the startup
/// sweep steps over it. So nothing so far has ever run `list` while another
/// cowork was alive over the same root — which is the only arrangement in which
/// either clause can fail. A second process that reconciles on the strength of
/// an epoch it read off a record would settle the first one's live work here,
/// and the row would come back `cancelled` for a worker that is still going.
///
/// The proof is taken from the store as well as from the row: a read that wrote
/// nothing leaves the generation and the owner exactly as they were, and a
/// generation that moved is a write whatever the row says.
@Suite
struct ListingALiveOwnersWorkDisturbsNothingJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `a second cowork lists a live owner's dispatch as running and writes nothing`()
        throws
    {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("list_journey_loiterer",
                          running: try stage.script("loiterer", loiteringWorker(recording: pids))))
        let records = self.records

        // The listing happens INSIDE the first process's session. A second
        // cowork started after the first had gone would be reading abandoned
        // work, which is the case every other journey here already covers.
        let alongside = SeenAlongside()
        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "LIST JOURNEY: loiter until stopped",
                          "backend": "list_journey_loiterer", "workspace": NSNull()]) },
            { replies in
                let id = identifier(replies[2])
                _ = processesRecorded(in: pids)
                alongside.before = storedRecord(id, under: records)
                alongside.page = try? listedPage(from: environment, maxRows: 20)
                alongside.after = storedRecord(id, under: records)
                return .call(id: 3, "dispatch_status", ["id": id])
            },
        ], environment: environment)

        let id = identifier(held[2])
        let workers = processesRecorded(in: pids)
        defer { stopSurvivors(workers) }

        let page = try #require(alongside.page, "the second cowork answered nothing at all")
        let row = try #require(page.row(id),
                               """
                                   a live owner's dispatch is not in the listing — refusing to \
                                   show it would make another process's work invisible, which \
                                   is not what read-only means: \(page.raw)
                                   """)
        #expect(row["state"] == "running",
                """
                    the worker is still going and the row says it ended: a second cowork \
                    settled a record it holds no guardian for (ADR 018 clause 15)
                    """)
        #expect(row["verdict"] == nil, "and nothing decided how work that has not ended went")

        let before = try #require(alongside.before, "the record was not on disk to compare")
        let after = try #require(alongside.after)
        let generation = try #require(before["generation"] as? Int,
                                      "the record on disk carries no generation to compare")
        let owner = try #require(before["owner"] as? String,
                                 "the record on disk names no owner, so there is no lease here")
        #expect(after["generation"] as? Int == generation,
                """
                    the generation moved across a `list`, so something was installed — \
                    ADR 016 clause 7 makes this tool read-only, and a write is a write \
                    whatever the row said
                    """)
        #expect(after["owner"] as? String == owner,
                "and the lease still names the process that took it")
        #expect(row["generation"] == "\(generation)",
                "the row reports the generation it read rather than one of its own")

        #expect(try #require(held[3]).text.contains("state: running"),
                "the owner's own view of its work is untouched")
        #expect(workers.contains { stillRunning($0) },
                "the worker is still there, which is why reporting an ending would be a lie")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `the same dispatch reads cancelled once its owner has gone`() throws {
        // The contrast, and the reason the answer above is not luck: what
        // changes is that the lease becomes available, not that time passed. A
        // build that never reconciled at all would pass the test above for
        // entirely the wrong reason.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("list_journey_loiterer",
                          running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "LIST JOURNEY: loiter until stopped",
                          "backend": "list_journey_loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        let id = identifier(held[2])
        defer { stopSurvivors(processesRecorded(in: pids)) }

        // The session above ended by signal, so it wrote nothing on its way
        // out. This process is the first one able to take the lease.
        let page = try listedPage(from: environment, maxRows: 20)

        #expect(page.row(id)?["state"] == "cancelled",
                """
                    once the lease can actually be taken the work is reconcilable, and owner \
                    loss ends `cancelled` rather than `failed` — no worker outcome was ever \
                    observed (ADR 018 clause 16): \(page.raw)
                    """)
        #expect(page.row(id)?["containment"] == "unchecked",
                "and the record says what was never checked instead of implying it was")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}

/// What the cowork started alongside the first one saw. A class because it is
/// written inside a conversation step and read after it.
private final class SeenAlongside: @unchecked Sendable {
    var page: ListedPage?
    var before: [String: Any]?
    var after: [String: Any]?
}
//: @use-case:end dispatch.enumeration.listing_a_live_owners_work_disturbs_nothing

import Foundation
import Testing

/// The journey for
/// `dispatch.durability.a_record_whose_owner_is_alive_is_nobody_elses_to_settle`.
///
/// The row claims ownership is a lease that has to be TAKEN rather than a name
/// somebody wrote down: a second cowork leaves a live owner's work alone but
/// still lets it be read, takes responsibility only once the owner's lease can
/// genuinely be acquired, passes over one damaged record rather than abandoning
/// every other owner's work, and leaves a record carrying no owner at all
/// completely alone.
///
/// Every one of those needs two real processes. A lease is proved by acquiring
/// it, and there is nothing to acquire inside a single process — the same store
/// instance would hand itself the lock and the whole mechanism would be
/// invisible. So this starts one cowork, gives it live work, and then starts
/// another over the same records root while the first is still there.
///
/// Two outcomes are NOT proven here, and the row stays `planned` because of the
/// first of them.
///
/// **The restraint shown below is the SWEEP's, and it is not the whole rule the
/// row states.** A second cowork asked to `cancel` a live owner's dispatch does
/// not decline: it commits the ending, settles it, and answers the caller — with
/// the owner's worker still running and its guardian never told, because the
/// registry's cancellation path checks no ownership at all. So "a record whose
/// owner is alive is refused by name, and nothing is written" holds on the
/// reconciliation path and not on the one a caller can actually reach. That is a
/// disagreement between the row and the code rather than a gap in this journey,
/// and it is left for somebody to decide about rather than papered over here.
///
/// The other is smaller: a process refusing to construct under an epoch it does
/// not hold cannot be reached from outside, because every cowork mints its own
/// epoch and no caller can name one.
@Suite
struct LiveOwnersRecordIsNobodyElsesJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `a second cowork reads a live owner's dispatch and settles nothing, until the owner has gone`()
        throws
    {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        // The second cowork runs INSIDE the first one's session, which is the
        // only arrangement that proves anything: a second process started after
        // the first had gone would be reconciling abandoned work, not declining
        // to touch live work.
        let alongside = SeenAlongside()
        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                let id = identifier(replies[2])
                _ = processesRecorded(in: pids)
                alongside.status = try? ask(
                    [.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                    environment: environment)[2]?.text
                return .call(id: 3, "dispatch_status", ["id": id])
            },
        ], environment: environment)

        let id = identifier(held[2])
        let orphans = processesRecorded(in: pids)
        defer { stopSurvivors(orphans) }

        let read = try #require(alongside.status)
        #expect(read.contains("state: running"),
                "reading somebody else's live work is allowed; refusing it would make their work invisible")
        #expect(!read.contains("verdict:"),
                "and nothing was settled — the owner is alive, so its work is nobody else's to end")
        #expect(try #require(held[3]).text.contains("state: running"),
                "the owner's own view is untouched too")

        // Now the owner is gone — the session above ended by signal, so it wrote
        // nothing on its way out — and the same second-process read reaches the
        // opposite answer. The contrast is the evidence: what changed is that
        // the lease became available, not that time passed.
        let after = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: environment)
        #expect(try #require(after[2]).text.contains("state: cancelled"),
                "only once the lease can actually be taken is the work reconcilable")
    }

    @Test func `a second cowork cannot cancel a live owner's dispatch`() throws {
        // The test above proves a second process does not settle by ACCIDENT —
        // it reads, and reading changes nothing. This proves it cannot settle on
        // PURPOSE, which is a different claim and the one the row makes:
        // refused by name.
        //
        // The failure it pins was reproduced against the built binary. A second
        // cowork was asked to cancel, answered `cancelled` with `output:
        // complete`, and the worker carried on running. The record is then
        // terminal AND settled, so no later sweep revisits it — the worker is
        // unmanaged and invisible for good, and cowork has published an ending
        // for work nothing stopped. The lease is enforced on reconciliation and
        // not on the ordinary path.
        let pids = stage.path("cancel-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("cancel-loiterer",
                                                                loiteringWorker(recording: pids))))

        let alongside = SeenAlongside()
        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                let id = identifier(replies[2])
                _ = processesRecorded(in: pids)
                // A second cowork, alive at the same moment as the first, asking
                // to end work it does not own.
                alongside.status = try? ask(
                    [.initialize, .initialized, .call(id: 2, "dispatch_cancel", ["id": id])],
                    environment: environment)[2]?.text
                return .call(id: 3, "dispatch_status", ["id": id])
            },
        ], environment: environment)

        let workers = processesRecorded(in: pids)
        defer { stopSurvivors(workers) }

        let answer = try #require(alongside.status)
        #expect(answer.contains("refused"),
                """
                settling another process's live work is refused BY NAME, so the caller                 learns whose record it was rather than that nothing happened
                """)
        #expect(!answer.contains("state: cancelled"),
                "cowork must never report an ending for work it did not stop")
        #expect(try #require(held[3]).text.contains("state: running"),
                "and the owner's own view of its work is untouched")
        #expect(workers.contains { stillRunning($0) },
                "the worker is still going, which is why claiming it ended would be a lie")
    }

    @Test func `a damaged record does not stop another owner's work being settled`() throws {
        let first = stage.path("first-pids")
        let second = stage.path("second-pids")
        let environment = try stage.configured(
            stage.backend("one", running: try stage.script("one", loiteringWorker(recording: first)))
            + stage.backend("two", running: try stage.script("two",
                                                             loiteringWorker(recording: second))))

        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "one", "backend": "one", "workspace": NSNull()]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "two", "backend": "two", "workspace": NSNull()]) },
            { _ in
                _ = processesRecorded(in: first)
                _ = processesRecorded(in: second)
                return .notification(method: "notifications/initialized")
            },
        ], environment: environment)

        let damaged = identifier(held[2])
        let intact = identifier(held[3])
        let orphans = processesRecorded(in: first) + processesRecorded(in: second)
        defer { stopSurvivors(orphans) }

        // Conspicuously not JSON, so nothing about this can be mistaken for a
        // record from an older build that a later one might still read.
        try Data("this record was deliberately ruined by a journey".utf8)
            .write(to: recordFile(of: damaged, under: records))

        let later = try ask([.initialize, .initialized,
                             .call(id: 2, "dispatch_status", ["id": damaged]),
                             .call(id: 3, "dispatch_status", ["id": intact])],
                            environment: environment)

        let unreadable = try #require(later[2])
        #expect(unreadable.isError)
        #expect(unreadable.text.contains("fault"),
                "cowork cannot tell you what happened is not the same as this never happened")
        #expect(try #require(later[3]).text.contains("state: cancelled"),
                "one damaged record must not abandon every other record the same owner left behind")
    }

    @Test func `a record carrying no owner at all is left exactly as it is`() throws {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        let id = identifier(held[2])
        let orphans = processesRecorded(in: pids)
        defer { stopSurvivors(orphans) }

        // A record from a build that predates leases, which is the only way one
        // arrives with no owner. Written rather than produced, because this
        // build cannot make one — and what the row is about is what a NEW cowork
        // does when it meets one, not how it came to exist.
        var stored = try #require(storedRecord(id, under: records))
        #expect(stored["owner"] != nil, "it was owned, so removing the owner removes something real")
        stored["owner"] = nil
        try JSONSerialization.data(withJSONObject: stored, options: [.sortedKeys])
            .write(to: recordFile(of: id, under: records))

        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: environment)
        #expect(try #require(later[2]).text.contains("state: running"),
                "inventing an owner would let this build settle the live work of an older one")
    }
}

/// What the cowork started alongside the first one saw. A class because it is
/// written inside a conversation step and read after it.
private final class SeenAlongside: @unchecked Sendable {
    var status: String?
}

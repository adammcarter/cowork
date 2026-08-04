import Foundation
import Testing

/// The journey for
/// `dispatch.durability.two_processes_over_one_record_still_produce_one_ending`.
///
/// The row claims that however many cowork processes are looking at one record,
/// exactly one ending is ever committed, and that a claimant which lost is told
/// which ending stood rather than that nothing happened.
///
/// It is the row that cannot exist below the transport at all. The exclusion
/// under test holds across PROCESSES: a single process serialising in memory
/// would pass every version of this test while the promise it is supposed to
/// keep was broken, which is exactly the defect the lock was added for. So this
/// starts several real coworks over one records root and lets them collide.
///
/// Counting endings from outside needs a control, because every claimant here
/// commits the same verdict and the record can only show one. The count used is
/// the record's own generation, which advances once per install: an abandoned
/// dispatch reconciled by ONE process reaches a generation, and the same
/// scenario run against several racing processes must reach exactly the same
/// one. A second ending would be another install and would show up as another
/// generation.
///
/// Three outcomes are NOT proven here. Running the same race with the exclusion
/// deliberately removed needs the store's locking seam, which has no route
/// through the transport; that the check and the install are one step is a shape
/// argument about the store rather than something a caller can observe; and that
/// replacing the record underneath a held exclusion does not release it is about
/// which file the lock is taken on, which nothing outside the store can see. All
/// three are pinned in `FileSystemDispatchRecordsTests`.
@Suite
struct OneEndingAcrossTwoProcessesJourney {

    @Test func `several processes reconciling one abandoned record commit exactly one ending`()
        throws
    {
        let alone = try abandonedRecord(reconciledBy: 1)
        defer { stopSurvivors(alone.survivors) }
        let crowded = try abandonedRecord(reconciledBy: 5)
        defer { stopSurvivors(crowded.survivors) }

        // A racer that could not take the lost owner's lease declines and leaves
        // the record exactly as it found it, which is the ordinary answer rather
        // than a failure. What must never appear is a SECOND ending: an answer
        // that is neither the one that won nor the untouched record it replaced.
        for read in crowded.readings {
            #expect(read.contains("state: cancelled") || read.contains("state: running"),
                    "a process either committed the one ending or left the record alone")
            guard read.contains("state: cancelled") else { continue }
            #expect(read.contains("diagnostic: owner-lost"))
            #expect(read.components(separatedBy: "diagnostic: owner-lost").count == 2,
                    "one ending, so one set of diagnostics — not one per claimant")
        }
        #expect(crowded.readings.contains { $0.contains("state: cancelled") },
                "at least one of them did take responsibility, or this raced nothing")
        let epochs = Set(crowded.readings.compactMap { read in
            read.split(separator: "\n").first { $0.hasPrefix("diagnostic: epoch=") }.map(String.init)
        })
        #expect(epochs.count == 1,
                "and every process that saw an ending saw the same one, written about the same lost process")

        #expect(crowded.generation == alone.generation,
                """
                five processes racing installed as many versions as one process working alone, \
                which is only true if four of them were excluded from committing an ending
                """)
    }

    @Test func `a cancel that arrives after another process's ending reads back the ending that stood`()
        throws
    {
        let stage = try JourneyStage()
        let environment = try stage.configured(
            stage.backend("talker", running: try stage.script("talker", "printf 'finished\\n'")))

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "speak", "backend": "talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": replies[2]?.text ?? "", "timeout_seconds": 20]) },
        ], environment: environment)
        let id = try #require(ran[2]).text
        #expect(try #require(ran[3]).text.contains("state: succeeded"))

        // A different process, asking for an ending that was decided before it
        // ever started. It is entitled to an answer, and the answer is the
        // ending that won rather than a refusal or a silence.
        let late = try ask([.initialize, .initialized, .call(id: 2, "cancel", ["id": id])],
                           environment: environment)
        let told = try #require(late[2])

        #expect(!told.isError,
                "asking for a stopped dispatch to stop is not an error; it is stopped")
        #expect(told.text.contains("state: succeeded"),
                "the loser is told which ending stood, not that nothing happened")
        #expect(told.text.contains("verdict: succeeded (exit_code_only)"))
        #expect(!told.text.contains("cancelled"),
                "and the first ending is immutable — a later claim is discarded, never applied")
    }

    /// One abandoned `running` record, then `processes` fresh coworks started at
    /// once over it, each of which will try to take responsibility for it.
    ///
    /// The abandonment is real: the first session is ended by a signal, so it
    /// writes no ending, stops no worker, and leaves its lease to be taken.
    private func abandonedRecord(reconciledBy processes: Int) throws
        -> (generation: Int, readings: [String], survivors: [pid_t]) {
        let stage = try JourneyStage()
        let records = URL(fileURLWithPath: stage.path("dispatches"))
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "status", ["id": replies[2]?.text ?? ""])
            },
        ], environment: environment)
        let id = try #require(held[2]).text
        #expect(try #require(held[3]).text.contains("state: running"),
                "there was live work to abandon, which is what gives the race something to settle")

        let collected = Readings()
        let racers = (0..<processes).map { _ in
            Thread {
                let read = try? ask([.initialize, .initialized, .call(id: 2, "status", ["id": id])],
                                    environment: environment)[2]?.text
                collected.add(read ?? "")
            }
        }
        for racer in racers { racer.start() }
        while racers.contains(where: { !$0.isFinished }) { usleep(2000) }

        let stored = try #require(storedRecord(id, under: records))
        // Asserted here so the generation comparison above cannot pass on two
        // runs that both got nowhere.
        #expect(stored["state"] as? String == "cancelled",
                "the abandoned record really was reconciled, so its generation counts something")
        return (try #require(stored["generation"] as? Int), collected.all,
                processesRecorded(in: pids))
    }
}

/// What the racing processes each read back. A class because every racer writes
/// into it from its own thread.
private final class Readings: @unchecked Sendable {
    private let lock = NSLock()
    private var readings: [String] = []

    var all: [String] { lock.withLock { readings } }
    func add(_ reading: String) { lock.withLock { readings.append(reading) } }
}

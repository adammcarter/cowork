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
/// Racing several coworks proves the endings COME OUT at one, which is the
/// promise. It does not prove WHY, and the difference matters: an exclusion that
/// admitted a second holder would still usually produce one ending, because the
/// window two racers have to overlap in is a few milliseconds wide and losing
/// that race is the ordinary outcome. So the strength of the lock is pinned
/// separately, by `a claim waits behind a foreign process holding the record`
/// below, which needs no race at all.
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

    @Test func `a claim waits behind a foreign process holding the record`() throws {
        // WHAT THIS CATCHES THAT A RACE CANNOT.
        //
        // "Exactly one ending" rests on cowork taking an EXCLUSIVE advisory lock
        // over the record. Every test that proves cowork respects a lock somebody
        // else holds is blind to which lock cowork itself asks for: an exclusive
        // holder blocks a shared request exactly as it blocks an exclusive one,
        // so a cowork downgraded to a SHARED lock passes all of them — and two
        // shared holders are compatible, which is two processes inside one
        // record at once.
        //
        // Told apart by inverting the holder. The foreign process here takes a
        // SHARED lock, which POSIX `flock` admits alongside another shared
        // request and refuses to an exclusive one. So a cowork that takes the
        // exclusive lock it promises MUST come to a stop here, and one that
        // quietly settled for a shared lock walks straight past.
        //
        // No race, no scheduler, no sleep standing in for exclusion: the foreign
        // lock is provably held before the call is made, and it is released by
        // this test rather than by a timer.
        let stage = try JourneyStage()
        let records = URL(fileURLWithPath: stage.path("dispatches"))
        let heldPids = stage.path("held-worker-pids")
        let freePids = stage.path("free-worker-pids")
        let environment = try stage.configured(
            stage.backend("held", running: try stage.script(
                "held", loiteringWorker(recording: heldPids)))
            + stage.backend("free", running: try stage.script(
                "free", loiteringWorker(recording: freePids))))

        let cowork = try PostedSession(environment: environment)
        defer {
            cowork.stop()
            stopSurvivors(processesRecorded(in: heldPids, within: 1)
                + processesRecorded(in: freePids, within: 1))
        }
        cowork.post(.initialize)
        _ = try #require(cowork.reply(to: 1, within: patience),
                         "cowork answered the handshake")
        cowork.post(.initialized)

        cowork.post(.call(id: 2, "dispatch_start",
                          ["intent": "a journey dispatch", "task": "loiter", "backend": "held", "workspace": NSNull()]))
        let guarded = identifier(try #require(cowork.reply(to: 2, within: patience)))
        cowork.post(.call(id: 3, "dispatch_start",
                          ["intent": "a journey dispatch", "task": "loiter", "backend": "free", "workspace": NSNull()]))
        let unguarded = identifier(try #require(cowork.reply(to: 3, within: patience)))
        #expect(guarded.hasPrefix("d_") && unguarded.hasPrefix("d_"),
                "two live dispatches to cancel, or there is nothing to hold the record of")

        // THE CONTROL, and it runs first so nothing it does is waiting on
        // anything. Cancelling a record NOBODY holds has to come back well
        // inside the same window the guarded one is judged against — otherwise
        // a silence later could be cowork being slow rather than cowork being
        // excluded, and the whole test would be measuring the machine.
        cowork.post(.call(id: 4, "dispatch_cancel", ["id": unguarded]))
        let freely = try #require(cowork.reply(to: 4, within: patience),
                                  "with nobody holding the record, a cancel answers")
        #expect(freely.text.contains("state: cancelled"))

        // Now the same call, against a record a genuinely separate process is
        // holding a SHARED lock on. Its own process on purpose: two claimants
        // inside one process serialise on this store's in-process mutex and
        // never reach the file lock at all, so an in-process stand-in would
        // measure the wrong mechanism entirely.
        let lockFile = records.appendingPathComponent(guarded)
            .appendingPathComponent("record.lock")
        #expect(waitForFile(lockFile.path),
                "the store made this record's lock file, so there is one inode to share")
        let holder = try ForeignShare(of: lockFile,
                                      announcing: URL(fileURLWithPath: stage.path("shared")),
                                      until: URL(fileURLWithPath: stage.path("release")))
        defer { holder.letGo(); holder.waitUntilFinished() }
        #expect(waitForFile(holder.announcement.path),
                "the foreign shared lock is HELD — not requested, held — before the claim is made")

        cowork.post(.call(id: 5, "dispatch_cancel", ["id": guarded]))
        #expect(cowork.reply(to: 5, within: patience) == nil,
                """
                another process holds a shared lock on this record, so an exclusive \
                claim cannot be granted and cowork must still be waiting for it. \
                An answer here is cowork having taken a lock it can share, which is \
                two processes inside one record and the second ending this row forbids
                """)

        // Released — and the claim that was waiting has to go through. Without
        // this the assertion above would pass just as well for a cowork that had
        // crashed, wedged, or never taken the lock at all.
        holder.letGo()
        holder.waitUntilFinished()
        let eventually = try #require(cowork.reply(to: 5, within: 30),
                                      "once the record is free the waiting claim proceeds")
        #expect(eventually.text.contains("state: cancelled"),
                "and it committed the ending it was waiting to commit")
    }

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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "speak", "backend": "talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let id = identifier(ran[2])
        #expect(try #require(ran[3]).text.contains("state: succeeded"))

        // A different process, asking for an ending that was decided before it
        // ever started. It is entitled to an answer, and the answer is the
        // ending that won rather than a refusal or a silence.
        let late = try ask([.initialize, .initialized, .call(id: 2, "dispatch_cancel", ["id": id])],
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
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)
        let id = identifier(held[2])
        #expect(try #require(held[3]).text.contains("state: running"),
                "there was live work to abandon, which is what gives the race something to settle")

        let collected = Readings()
        let racers = (0..<processes).map { _ in
            Thread {
                let read = try? ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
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

/// How long a call is given, and how long a call that must NOT answer is watched
/// for.
///
/// One number for both, so the two are like for like: a silence is only evidence
/// of exclusion if a call that is not excluded answers inside the same window.
///
/// Generous on purpose, and safe in the direction that matters. A cowork waiting
/// on a lock waits for as long as it is held, so lengthening this cannot make
/// the excluded call answer — it can only give the control more room on a loaded
/// machine. Measured on this machine: the control answers in about a quarter of
/// a second, so this is roughly forty times what it costs.
private let patience: TimeInterval = 10

/// A separate process holding a SHARED advisory lock on a file, released only
/// when told to.
///
/// Shared rather than exclusive, and that is the entire point. An exclusive
/// holder refuses everybody, so watching cowork wait behind one says nothing
/// about which lock cowork asked for. A shared holder refuses only an exclusive
/// request — so cowork waiting behind THIS is cowork proving it asked for the
/// exclusive lock the one-ending rule is built on.
private final class ForeignShare {
    let announcement: URL
    private let release: URL
    private let process = Process()

    init(of lockFile: URL, announcing announcement: URL, until release: URL) throws {
        self.announcement = announcement
        self.release = release
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        // Announced only AFTER the lock is granted, so a journey that waits for
        // the announcement is waiting on a lock that is held rather than on a
        // process that has been started.
        process.arguments = ["-c", """
            import fcntl, os, sys, time
            fd = os.open(sys.argv[1], os.O_CREAT | os.O_RDWR, 0o600)
            fcntl.flock(fd, fcntl.LOCK_SH)
            open(sys.argv[2], 'w').write('shared')
            while not os.path.exists(sys.argv[3]):
                time.sleep(0.02)
            fcntl.flock(fd, fcntl.LOCK_UN)
            """, lockFile.path, announcement.path, release.path]
        try process.run()
    }

    func letGo() { try? "go".write(to: release, atomically: true, encoding: .utf8) }
    func waitUntilFinished() { process.waitUntilExit() }
}

private func waitForFile(_ path: String, within seconds: TimeInterval = 20) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if FileManager.default.fileExists(atPath: path) { return true }
        usleep(5000)
    }
    return FileManager.default.fileExists(atPath: path)
}

/// A cowork process a journey can ask something and then LEAVE, while the answer
/// is still outstanding.
///
/// `converse` and `ask` cannot do this. Both wait for each reply before the next
/// line of the test runs, so a call that is SUPPOSED to be stuck has nowhere to
/// be observed from — the harness would sit on it for thirty seconds and then
/// hand back a result with a hole in it, indistinguishable from a cowork that
/// answered nothing for any other reason. Here the request is posted and the
/// test carries on, which is the only way to ask whether an answer has arrived
/// YET and to change the world while it has not.
private final class PostedSession {
    private let cowork = Process()
    private let input = Pipe()
    private let answers = Answers()

    init(environment: [String: String]) throws {
        cowork.executableURL = try coworkBinary()
        cowork.environment = ProcessInfo.processInfo.environment
            .merging(environment) { _, new in new }
        let output = Pipe()
        cowork.standardInput = input
        cowork.standardOutput = output
        cowork.standardError = FileHandle.nullDevice
        try cowork.run()

        // Read on its own thread, for the reason the rest of the harness gives:
        // `availableData` blocks, so a deadline checked around it could never
        // fire — and a deadline that cannot fire is exactly what this journey
        // needs to work.
        let answers = self.answers
        let handle = output.fileHandleForReading
        Thread {
            var buffer = Data()
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { return }
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: 0x0A) {
                    let line = buffer[buffer.startIndex..<newline]
                    buffer.removeSubrange(buffer.startIndex...newline)
                    guard !line.isEmpty,
                          let object = try? JSONSerialization.jsonObject(with: line)
                              as? [String: Any],
                          let id = object["id"] as? Int
                    else { continue }
                    answers.record(id, object["result"] as? [String: Any]
                        ?? object["error"] as? [String: Any] ?? [:])
                }
            }
        }.start()
    }

    func post(_ message: Message) {
        guard var line = try? JSONSerialization.data(withJSONObject: message.line)
        else { return }
        line.append(0x0A)
        // The throwing write: a cowork that has already gone must fail this
        // call rather than raise SIGPIPE and take the whole bundle with it.
        try? input.fileHandleForWriting.write(contentsOf: line)
    }

    /// The answer to `id` once it arrives, or `nil` for one that has not arrived
    /// inside `patience`.
    ///
    /// `nil` is an OBSERVATION here rather than a failure. It is how a caller
    /// sees that cowork is still waiting for something, which is the fact this
    /// journey exists to establish.
    func reply(to id: Int, within patience: TimeInterval) -> [String: Any]? {
        let deadline = Date().addingTimeInterval(patience)
        while Date() < deadline {
            if let answer = answers.answer(to: id) { return answer }
            usleep(5000)
        }
        return answers.answer(to: id)
    }

    func stop() {
        if cowork.isRunning { cowork.terminate() }
        cowork.waitUntilExit()
    }
}

/// What the reader thread has taken off the pipe. A class behind a lock because
/// the test asks about it from a different thread than the one filling it.
private final class Answers: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [Int: [String: Any]] = [:]

    func record(_ id: Int, _ reply: [String: Any]) {
        lock.withLock { replies[id] = reply }
    }

    func answer(to id: Int) -> [String: Any]? { lock.withLock { replies[id] } }
}

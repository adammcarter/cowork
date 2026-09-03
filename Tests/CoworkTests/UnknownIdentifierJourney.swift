//: @use-case:dispatch.observe.an_unknown_identifier_is_refused_and_reading_changes_nothing
import Foundation
import Testing

/// The journey for `dispatch.observe.an_unknown_identifier_is_refused_and_reading_changes_nothing`.
///
/// The row claims three answers stay distinct: an identifier nobody issued is
/// REFUSED by name, a record cowork cannot read is a FAULT, and reading a live
/// dispatch changes nothing about it. The first two are the ones a plausible
/// empty answer would blur — an orchestrator that lost track of an identifier
/// and a store that has gone wrong need opposite responses, and only one of
/// them is the caller's to fix.
///
/// The read-changes-nothing half needs a real worker: it is only meaningful
/// while something is genuinely running to be disturbed, and a stub is
/// unchanged by everything.
///
/// The fault half is asked of `wait` as well as of `status`, and separately at
/// each of the two moments `wait` reads a record — before it holds, and again
/// after it comes back. They are different reads on different bytes: the second
/// one answers about a record that was intact when the caller asked and broke
/// while they were waiting, which is the arm a suite that only ever damages
/// records BEFORE a call cannot see.
@Suite
struct UnknownIdentifierJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Hold until cowork's mirror has published an account for this dispatch,
    /// which is the precondition for a reply carrying a liveness block at all.
    ///
    /// A bounded poll rather than a sleep: a sleep long enough to be safe under
    /// load is a sleep paid on every green run, and one short enough not to be
    /// is the flake it was meant to remove.
    private static func waitForMirror(of id: String, in environment: [String: String]) {
        guard let root = environment["COWORK_RECORDS"] else { return }
        let account = URL(fileURLWithPath: root).appendingPathComponent(id)
            .appendingPathComponent("live").appendingPathComponent("stdout.account")
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: account.path) { return }
            usleep(20_000)
        }
    }

    @Test func `an identifier nobody issued is refused by name on every tool that takes one`()
        throws
    {
        let environment = try stage.configured(
            stage.backend("any", running: try stage.script("any", "printf 'done'")))

        let replies = try ask([.initialize, .initialized,
                               .call(id: 2, "dispatch_status", ["id": "d_nobody-issued-this"]),
                               .call(id: 3, "dispatch_wait",
                                     ["id": "d_nobody-issued-this", "timeout_seconds": 5]),
                               .call(id: 4, "dispatch_cancel", ["id": "d_nobody-issued-this"])],
                              environment: environment)

        for reply in [2, 3, 4] {
            let refused = try #require(replies[reply])
            #expect(refused.isError)
            #expect(refused.text.hasPrefix("refused: "),
                    "the caller's to correct, and machine-readably so")
            #expect(refused.text.contains("no such dispatch: d_nobody-issued-this"),
                    "never an empty record that might mean something")
        }
    }

    @Test func `reading a running dispatch twice gives the same answer and leaves it running`()
        throws
    {
        let environment = try stage.configured(
            stage.backend("slow", running: try stage.script("slow", "sleep 4\nprintf 'in the end'")))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "keep going", "backend": "slow", "workspace": NSNull()]) },
            { replies in
                // STAGED BEFORE THE FIRST READ, and the bracket is the point.
                //
                // The block this test steps over exists only once cowork's own
                // mirror has published an account, and the mirror beats on its
                // own clock. Read immediately after `dispatch` returns, the
                // first status can arrive before the first publication — and the
                // staging assertion below then fails while nothing whatever is
                // wrong with the product.
                //
                // Measured on byte-identical code: green in isolation, green in
                // a whole suite at 18:26, red in the same suite at 21:13 under
                // heavier load. So the fixture waits for its own precondition
                // and names the machine when it cannot get one — the discipline
                // `ARecordChangesOnlyWhenItsDispatchDoesJourney` already carries,
                // and which this file was missed out of when that one was fixed.
                Self.waitForMirror(of: identifier(replies[2]), in: environment)
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
            { replies in .call(id: 4, "dispatch_status", ["id": identifier(replies[2])]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 30]) },
        ], environment: environment)

        let once = try #require(replies[3]).text
        let twice = try #require(replies[4]).text
        // THE CLAIM IS UNCHANGED. THE ASSUMPTION UNDER IT EXPIRED.
        //
        // This compared the two replies WHOLE, and that was the right
        // implementation of "reading changes nothing" for exactly as long as
        // nothing in a reply varied with anything but the dispatch. A status
        // about a LIVE dispatch now carries a liveness block, and one line of it
        // — how long ago cowork's own mirror last published — is a clock read at
        // render time (`MirrorLiveness.swift:170`,
        // `max(0, Date().timeIntervalSince(written))`).
        //
        // Measured, driving the built binary: two reads of one running dispatch
        // differ once more than TWENTY MILLISECONDS separates them, and the
        // difference is that line alone. Inside the suite this failed about one
        // run in five — which is the shape that matters here, because a defect
        // that reads as flakiness is the one that survives review. It passed the
        // run before the one that caught it.
        //
        // So the comparison moves to the region above the fence, and it is a
        // BOUNDARY rather than a list of key names: a filter naming today's three
        // lines would rot the first time a fourth was added, and would rot
        // silently. What is still asserted is what was always meant — reading is
        // not a way of changing anything — over every byte whose value a read
        // could possibly have affected.
        //
        // What this no longer covers is covered better, not dropped: whole-reply
        // equality including the block is asserted where it is actually true, in
        // `ARecordChangesOnlyWhenItsDispatchDoesJourney`.
        #expect(timeInvariant(once) == timeInvariant(twice),
                "reading is not a way of changing anything")
        #expect(livenessBlock(in: once) != nil, """
            the staging holds: this dispatch is live and its reply carries a liveness block, so \
            the assertion above is genuinely stepping over something rather than comparing two \
            replies that never had a fence in them: \(once)
            """)
        #expect(twice.contains("state: running") || twice.contains("state: launching"))

        // The dispatch reaches the ending it was always going to reach, which
        // is what proves the reads were free.
        let eventual = try #require(replies[5]).text
        #expect(eventual.contains("state: succeeded"))
        #expect(spokenOnStdout(eventual) == "in the end")
    }

    @Test func `a record cowork cannot read is a fault, not an absent dispatch`() throws {
        // Damaged on disk after the run, then read back by a second cowork —
        // which is the only way the two answers can be told apart at all. An
        // unreadable record answered as `no such dispatch` would tell a caller
        // its work never existed, when what happened is that the store broke.
        let environment = try stage.configured(
            stage.backend("quick", running: try stage.script("quick", "printf 'done'")))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "something worth losing", "backend": "quick",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)

        let id = identifier(replies[2])
        let record = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))
            .appendingPathComponent(id)
            .appendingPathComponent("record.json")
        try "{ this was a record once".write(to: record, atomically: true, encoding: .utf8)

        let read = try ask([.initialize, .initialized,
                            .call(id: 2, "dispatch_status", ["id": id])],
                           environment: environment)

        let answer = try #require(read[2])
        #expect(answer.isError)
        #expect(answer.text.hasPrefix("fault: "),
                "cowork failing at its own job, not the caller naming something absent")
        #expect(!answer.text.contains("no such dispatch"))
    }

    @Test func `a wait on a record cowork cannot read is a fault, not an absent dispatch`() throws {
        // The same damage the arm above makes, asked of the tool that takes a
        // limit. `wait` is the one tool that answers this question for itself
        // rather than through the reader every other tool shares, and a caller
        // told `no such dispatch` about a record sitting on disk stops looking
        // — which is the worse of the two wrong answers.
        //
        // Broken BEFORE the call, so it is the read `wait` makes on its way in
        // that must not collapse. The arm below asks the same of the read it
        // makes on its way out.
        let environment = try stage.configured(
            stage.backend("quick", running: try stage.script("quick", "printf 'done'")))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "something worth losing", "backend": "quick",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)

        // The premise, asserted rather than assumed: there was a whole,
        // readable, finished dispatch here before anything was done to it.
        #expect(try #require(replies[3]).text.contains("state: succeeded"),
                "the dispatch never reached an ending, so the damage below is not the difference")

        let id = identifier(replies[2])
        let record = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))
            .appendingPathComponent(id)
            .appendingPathComponent("record.json")
        try "{ this was a record once".write(to: record, atomically: true, encoding: .utf8)

        // The limit is deliberately enormous, and the elapsed time below is
        // what it is for: a record nothing can read does not become readable by
        // being waited on, so this call has to come back at once rather than
        // hold a caller against damage.
        let started = Date()
        let read = try ask([.initialize, .initialized,
                            .call(id: 2, "dispatch_wait", ["id": id, "timeout_seconds": 300])],
                           environment: environment)

        let answer = try #require(read[2])
        #expect(answer.isError)
        #expect(answer.text.hasPrefix("fault: "), """
        cowork failing at its own job, not the caller naming something absent — the store can \
        tell these apart and the answer must too: \(answer.text)
        """)
        #expect(!answer.text.contains("no such dispatch"), """
        a record that is demonstrably on disk was reported as one nobody ever minted, which \
        sends whoever reads it after a lost identifier instead of a damaged record: \(answer.text)
        """)
        #expect(Date().timeIntervalSince(started) < 30,
                "answered at once, rather than held for a limit against a record nothing can read")
    }

    @Test func `a record damaged while a wait is in flight is a fault, not an absent dispatch`()
        throws
    {
        // The arm a suite that damages records before a call cannot reach.
        // Here the record is whole when the caller asks and broken by the time
        // the answer is composed, so the read that decides what is said is the
        // one AFTER the wait comes back — and hardening only the read on the
        // way in leaves this answering `no such dispatch` about a dispatch that
        // is on disk and running.
        #expect(canaryIsAbsent)
        // A worker that writes down itself and the child it started, because
        // this journey ends with cowork holding a record it cannot read — so
        // nothing here can be relied on to tidy up on the way out, and a
        // journey that walked away would leave a sleeping worker per run.
        let pids = stage.path("patient-pids")
        let environment = try stage.configured(
            stage.backend("patient",
                          running: try stage.script("patient",
                                                    loiteringWorker(recording: pids, seconds: 20))))
        let records = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))
        let sabotage = Sabotage()
        let clock = WaitClock()

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "run long enough to be interrupted", "backend": "patient",
                          "workspace": NSNull()]) },
            { replies in
                let id = identifier(replies[2])
                // Held until the launch's own second write has landed. A
                // record damaged between `launching` and `running` is healed
                // by the write that follows, and this arm would then be about
                // an intact record.
                sabotage.noteRunning(runningOnDisk(id, under: records))
                damageRecord(of: id, under: records, after: 1.5, into: sabotage)
                clock.start()
                return .call(id: 3, "dispatch_wait", ["id": id, "timeout_seconds": 6])
            },
            { replies in
                clock.stop()
                return .call(id: 4, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        // The premises, each asserted rather than assumed, so a run that never
        // built the situation fails saying so instead of passing in silence.
        #expect(sabotage.sawRunning,
                "the dispatch was never seen running, so there was no intact record to break")
        #expect(sabotage.wasWritten, "the damage was never written, so nothing here was damaged")
        let spent = try #require(clock.seconds, "the wait was never timed")
        #expect(spent >= 4, """
        the wait came back after \(spent)s, before the damage could have reached a call that had \
        already begun holding — so this answer came from the read BEFORE the wait, and the read \
        after it, which is what this arm is about, was never exercised
        """)

        let answer = try #require(replies[3])
        #expect(answer.isError)
        #expect(answer.text.hasPrefix("fault: "), """
        a record that broke under a caller who was holding for it came back as one nobody ever \
        minted — the dispatch is on disk, and is still running: \(answer.text)
        """)
        #expect(!answer.text.contains("no such dispatch"), """
        the two answers were collapsed at the read after the wait, which is the one a fix to the \
        read before it never touches: \(answer.text)
        """)

        // The corroboration, and it is what tells a missed window apart from a
        // record something quietly healed: the damage was still there when the
        // wait answered, and the tool that already draws this line agrees.
        #expect(try #require(replies[4]).text.hasPrefix("fault: "),
                "the record was readable again by the end, so the wait was never asked about damage")
        #expect(canaryIsAbsent)
        stopSurvivors(processesRecorded(in: pids))
    }

    @Test func `a wait says no such dispatch only where there is genuinely no dispatch`() throws {
        // The control the two arms above are measured against. `fault` widened
        // until it swallowed the honest refusal would be the same bug facing
        // the other way: a caller who mistyped an identifier reads that cowork
        // is broken, and stops looking at the one thing they can fix.
        let environment = try stage.configured(
            stage.backend("quick", running: try stage.script("quick", "printf 'done'")))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_wait",
                         ["id": "d_nobody-issued-this", "timeout_seconds": 5]) },
            { _ in .call(id: 3, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "something ordinary", "backend": "quick",
                          "workspace": NSNull()]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": identifier(replies[3]), "timeout_seconds": 20]) },
        ], environment: environment)

        let absent = try #require(replies[2])
        #expect(absent.isError)
        #expect(absent.text.hasPrefix("refused: "),
                "an identifier nobody issued is the caller's to correct: \(absent.text)")
        #expect(absent.text.contains("no such dispatch: d_nobody-issued-this"),
                "and it is still said by name: \(absent.text)")

        let ordinary = try #require(replies[4])
        #expect(!ordinary.isError, "an ordinary wait is not an error: \(ordinary.text)")
        #expect(ordinary.text.contains("state: succeeded"),
                "the ending it was always going to reach: \(ordinary.text)")
        #expect(spokenOnStdout(ordinary.text) == "done",
                "and what the worker said, which is the reason to wait rather than poll")
    }
}

// MARK: Breaking a record under a caller who is holding for it

/// What the thread beside a wait established. A class because it is written
/// from a conversation step and from another thread, and read after both.
private final class Sabotage: @unchecked Sendable {
    private let lock = NSLock()
    private var running = false
    private var written = false

    var sawRunning: Bool { lock.withLock { running } }
    var wasWritten: Bool { lock.withLock { written } }
    func noteRunning(_ value: Bool) { lock.withLock { running = value } }
    func noteWritten(_ value: Bool) { lock.withLock { written = value } }
}

/// How long one call took, measured either side of it from within the
/// conversation — which is the only place a single call can be timed, because
/// the client sends the next step only once this one has been answered.
private final class WaitClock: @unchecked Sendable {
    private let lock = NSLock()
    private var began: Date?
    private var ended: Date?

    func start() { lock.withLock { began = Date() } }
    func stop() { lock.withLock { if ended == nil { ended = Date() } } }

    /// `nil` when the call was never both started and stopped, so a journey
    /// that lost its timing says so rather than asserting on a zero.
    var seconds: TimeInterval? {
        lock.withLock {
            guard let began, let ended else { return nil }
            return ended.timeIntervalSince(began)
        }
    }
}

/// Hold until the store says this dispatch is running.
///
/// Read from the store rather than asked of cowork, because what is needed is
/// the last write of the launch having landed — a caller-facing answer is one
/// process's view of that, and the write is what the damage has to follow.
private func runningOnDisk(_ id: String, under records: URL,
                           within seconds: TimeInterval = 30) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if let stored = storedRecord(id, under: records),
           stored["state"] as? String == "running" { return true }
        usleep(2000)
    }
    return false
}

/// Break this dispatch's record after a delay, from another thread.
///
/// A thread and not a step in the conversation, because the conversation sends
/// its next call only once the last has been answered — and the whole point
/// here is to change the world WHILE a call is outstanding.
///
/// Written atomically, so a reader arriving inside the window finds either the
/// whole record or the whole damage, never half of each; and the delay is
/// enormous beside the read it has to follow, so a wait that had not yet begun
/// holding is caught by the elapsed time rather than mistaken for one that had.
private func damageRecord(of id: String, under records: URL, after delay: TimeInterval,
                          into sabotage: Sabotage) {
    let saboteur = Thread {
        Thread.sleep(forTimeInterval: delay)
        let record = recordFile(of: id, under: records)
        let written: Void? = try? "{ this was a record once".write(to: record, atomically: true,
                                                                  encoding: .utf8)
        sabotage.noteWritten(written != nil)
    }
    saboteur.start()
}
//: @use-case:end dispatch.observe.an_unknown_identifier_is_refused_and_reading_changes_nothing

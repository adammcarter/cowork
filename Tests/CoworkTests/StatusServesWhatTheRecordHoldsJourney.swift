import Foundation
import Testing

/// The journey for `dispatch.observe.status_reports_what_was_recorded`.
///
/// `status` is a SERVED TOOL, and the row is about what a caller is told. A
/// library test can prove `Status.of(_:)` reads the record and `rendered`
/// prints it; it cannot prove the running server hands that rendering to a
/// client. The whole shape of the original defect was a field carried,
/// persisted, and then answered around — so a second layer answering around the
/// first is exactly the failure this row exists to catch, and only the binary
/// can see it.
///
/// Two facts, and both used to be guesses:
///
/// ```
///   containment   a literal `unchecked` in every state, so `fault` — the one
///                 value meaning a worker MAY HAVE SURVIVED — could not reach a
///                 caller at all
///   output        read off `output == nil`, so an ending settled with nothing
///                 to give was reported as one whose transcript is still
///                 arriving. It never arrives, and a polling client waits for
///                 ever
/// ```
///
/// **The record is the input and the served rendering is the output.** A
/// finished dispatch is made by the product, one field of its record is then
/// set to the value under test, and a FRESH cowork over that same records root
/// is asked. That second process holds none of the first one's memory and has
/// only the file to go on, which is exactly the reader this row is about — and
/// it is the same seam `TheLaunchWindowNamesUncertaintyJourney` uses to stage a
/// state that cannot be held open from outside.
///
/// Every value is parameterised where the defect was a CONSTANT: any single case
/// is satisfied by hard-coding that one, and only the set says the answer is
/// read off the file. The two facts a real run does produce on demand —
/// `containment: pending` on live work, and the workspace line — are driven
/// through real dispatches instead, because there is no reason to stage what
/// the product will hand over for the asking.
///
/// **`settlement: pending` is deliberately not planted.** Measured here: a
/// terminal record with a sealed capture and `settlement: pending` is
/// RECONCILED to `complete` on read, and the file on disk is rewritten. That is
/// the product settling an open question rather than serving a stale one, so a
/// journey asserting `output: pending` from a planted value would be asserting
/// that reconciliation does not happen.
@Suite
struct StatusServesWhatTheRecordHoldsJourney {
    private let stage: JourneyStage
    private let records: URL
    /// Where the loitering worker writes itself and its child, so a journey
    /// that deliberately orphans them can stop them again.
    private let pids: String

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
        pids = stage.path("worker-pids")
    }

    private enum Fault: Error, CustomStringConvertible {
        case noRecord(String)

        var description: String {
            switch self {
            case let .noRecord(id): "no record on disk for \(id), so there is nothing to serve"
            }
        }
    }

    private func configured() throws -> [String: String] {
        try stage.configured(
            stage.backend("talker",
                          running: try stage.script("talker", "printf 'the worker said this'\n"))
                + stage.backend("loiterer",
                                running: try stage.script("loiterer",
                                                          loiteringWorker(recording: pids))))
    }

    /// One finished dispatch, made by the product, and the identifier it was
    /// given. Waited out, so the record it leaves is a settled one.
    private func aFinishedDispatch(in environment: [String: String]) throws -> String {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "say something", "backend": "talker",
                                             "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                               "timeout_seconds": 20]) },
        ], environment: environment)
        return identifier(replies[2])
    }

    /// Put one value into the record and leave everything else exactly as the
    /// product wrote it.
    ///
    /// `nil` writes a JSON null, which is what an ending settled with nothing to
    /// give actually looks like on disk.
    private func recording(_ id: String, _ change: [String: Any?]) throws {
        guard var stored = storedRecord(id, under: records) else { throw Fault.noRecord(id) }
        for (key, value) in change { stored[key] = value ?? NSNull() }
        try JSONSerialization.data(withJSONObject: stored, options: [.sortedKeys])
            .write(to: recordFile(of: id, under: records))
    }

    /// What a SECOND cowork, holding nothing but this store, tells a caller.
    private func servedStatus(of id: String, in environment: [String: String]) throws -> String {
        let replies = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                              environment: environment)
        return replies[2]?.text ?? ""
    }

    /// The value of one `key: value` line, or nothing at all.
    ///
    /// Read as a whole line rather than searched for as a substring: a
    /// `contains("containment: fault")` cannot tell the line from a transcript
    /// that quotes it, and a transcript is caller-supplied text.
    private func line(_ key: String, in status: String) -> String? {
        status.split(separator: "\n", omittingEmptySubsequences: false)
            .first { $0.hasPrefix("\(key): ") }
            .map { String($0.dropFirst("\(key): ".count)) }
    }

    /// Cowork's own lines are there to be read. Without this every assertion
    /// about ONE line is satisfied by a rendering that lost most of itself.
    private func requireTheCompanions(_ status: String, of id: String) {
        #expect(line("id", in: status) == id, """
            the served status is not even about the dispatch that was asked about: \
            \(status.prefix(600))
            """)
        #expect(line("backend", in: status) == "talker", "\(status.prefix(600))")
        #expect(line("state", in: status) == "succeeded", "\(status.prefix(600))")
    }

    // MARK: Containment

    @Test(arguments: ["unchecked", "clean", "fault"])
    func `the containment the record holds is the word the server serves`(held: String) throws {
        // Parameterised because the defect was a CONSTANT: any single case could
        // be satisfied by hard-coding that one instead. `fault` is the case that
        // matters — it is the only value meaning something may still be running
        // — but a test that only checked `fault` could be passed by a different
        // constant. `clean` and `unchecked` are what make the set a set.
        #expect(canaryIsAbsent)
        let environment = try configured()
        let id = try aFinishedDispatch(in: environment)
        try recording(id, ["containment": held])

        let served = try servedStatus(of: id, in: environment)

        requireTheCompanions(served, of: id)
        #expect(line("containment", in: served) == held, """
            the record on disk holds `containment: \(held)` and the running server told a caller \
            `\(line("containment", in: served) ?? "nothing")`. A worker that may have survived is \
            the only thing a caller can act on here, and a server that answers around the field \
            is a fix nobody receives: \(served.prefix(600))
            """)
        #expect(canaryIsAbsent)
    }

    @Test func `a dispatch nobody has finished with is served as pending, not as unchecked`()
        throws
    {
        // `pending` and `unchecked` are different facts and a caller acts on
        // them differently: one says the question is still open, the other says
        // it was closed without being asked. Reporting live work as `unchecked`
        // claims a conclusion nothing has reached.
        //
        // Driven through a real running worker rather than planted, because this
        // is the one containment value the product hands over for the asking —
        // and asked inside the SAME session, because a second process would be
        // asking about work whose owner had just been taken away.
        #expect(canaryIsAbsent)
        let environment = try configured()

        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer",
                                             "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_status", ["id": identifier(replies[2])])
            },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let served = try #require(held[3], "status answered nothing at all").text

        #expect(line("state", in: served) == "running", """
            there is no live work here, so nothing below is about a dispatch nobody has finished \
            with: \(served.prefix(600))
            """)
        #expect(line("containment", in: served) == "pending", """
            live work was served as `\(line("containment", in: served) ?? "nothing")`. \
            `unchecked` says nobody looked and nobody is going to, which is a conclusion about a \
            dispatch that has not ended: \(served.prefix(600))
            """)
        #expect(canaryIsAbsent)
    }

    // MARK: Output settlement

    @Test(arguments: [("complete", "complete"),
                      ("persistence_uncertain", "persistence_uncertain"),
                      ("persistence_fault", "fault")])
    func `the settlement the record holds is the word the server serves`(
        recorded: String, told: String
    ) throws {
        // Three recorded words, and one of them is deliberately renamed on the
        // way out: a settlement that could not be WRITTEN becomes `fault`,
        // because `persistence_fault` describes where it broke and a caller
        // needs to know only that the evidence is not coming.
        //
        // `persistence_uncertain` is the arm that keeps this honest at both
        // ends. Reported as `complete` an uncertainty is silently vouched for;
        // reported as `fault` an answer that is probably fine is thrown away.
        #expect(canaryIsAbsent)
        let environment = try configured()
        let id = try aFinishedDispatch(in: environment)
        try recording(id, ["settlement": recorded])

        let served = try servedStatus(of: id, in: environment)

        requireTheCompanions(served, of: id)
        #expect(line("output", in: served) == told, """
            the record holds `settlement: \(recorded)` and the running server told a caller \
            `output: \(line("output", in: served) ?? "nothing")`: \(served.prefix(600))
            """)
        #expect(canaryIsAbsent)
    }

    @Test func `an ending settled with nothing to give does not promise a transcript`() throws {
        // THE LIVE DEFECT, at the surface it was actually reported on. An
        // owner-lost dispatch is reconciled with no output, so the settlement is
        // complete while the transcript stays absent — and a status derived from
        // `output == nil` tells every caller it is still coming. Nothing is
        // coming, and a polling client waits for ever.
        #expect(canaryIsAbsent)
        let environment = try configured()
        let id = try aFinishedDispatch(in: environment)
        try recording(id, ["output": nil, "settlement": "complete"])

        let served = try servedStatus(of: id, in: environment)

        requireTheCompanions(served, of: id)
        #expect(line("output", in: served) != "pending", """
            there is genuinely nothing to give, and the running server told a caller to keep \
            waiting for it: \(served.prefix(600))
            """)
        #expect(line("output", in: served) == "complete", """
            it is a finished answer, not a promise of one, and not a fault either: \
            \(served.prefix(600))
            """)
        #expect(!served.contains("--- stdout ---"), """
            a transcript was rendered for a record that holds none, so the answer is not being \
            read off the file at all: \(served.prefix(600))
            """)
        #expect(canaryIsAbsent)
    }

    // MARK: The workspace line

    @Test func `the workspace line says what cowork DID, and absence claims no authority`()
        throws
    {
        // Both branches together, because either alone is satisfied by a
        // constant: a renderer that always printed the path passes the granted
        // arm, and one that always printed a word of absence passes the other.
        // What is under test is that the line is READ OFF the record.
        //
        // `none applied` and never `unconfined`, which is the whole of the
        // distinction. `unconfined` describes the worker's AUTHORITY — that it
        // is loose on the machine by grant — and cowork established nothing of
        // the kind; a caller who reads it is told a boundary question was
        // settled that was never asked.
        #expect(canaryIsAbsent)
        let environment = try configured()
        let granted = URL(fileURLWithPath: stage.path("granted"))
        try FileManager.default.createDirectory(at: granted, withIntermediateDirectories: true)

        let run = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": "work in the directory I named",
                                             "backend": "talker", "workspace": granted.path]) },
            { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                               "timeout_seconds": 20]) },
            { _ in .call(id: 4, "dispatch_start", ["intent": "a journey dispatch", "task": "work wherever cowork is",
                                             "backend": "talker", "workspace": NSNull()]) },
            { replies in .call(id: 5, "dispatch_wait", ["id": identifier(replies[4]),
                                               "timeout_seconds": 20]) },
        ], environment: environment)

        let withGrant = try #require(run[3], "the granted dispatch was never waited on").text
        let withoutGrant = try #require(run[5], "the ungranted dispatch was never waited on").text

        #expect(line("workspace", in: withGrant) == granted.path, """
            cowork was handed \(granted.path) and told the caller \
            `\(line("workspace", in: withGrant) ?? "nothing")`. The line reports the name the \
            directory answered to, read off the record: \(withGrant.prefix(600))
            """)
        #expect(line("workspace", in: withoutGrant) == "none applied", """
            no grant was made and the server told the caller \
            `\(line("workspace", in: withoutGrant) ?? "nothing")`. An absent grant reports the \
            action cowork did not take: \(withoutGrant.prefix(600))
            """)
        for status in [withGrant, withoutGrant] {
            #expect(!status.lowercased().contains("unconfined"), """
                cowork may say what it DID; it may not describe what the worker is free to \
                reach, which is a containment claim nothing here established: \(status.prefix(600))
                """)
        }
        #expect(canaryIsAbsent)
    }
}

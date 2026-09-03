import Darwin
import Foundation
import Testing

/// The journey for
/// `dispatch.detach.a_worker_can_outlive_the_session_that_started_it`.
///
/// **Both halves, and the second one is what makes the first mean anything.** A
/// build that detached every worker would pass a survival test perfectly, so the
/// attached control runs the SAME worker, killed the SAME way, and must find it
/// gone. Without it the suite proves only that something survived, not that
/// cowork decided which.
///
/// **The fixture writes to stdout on a beat, and that is load-bearing rather
/// than decorative.** Measured 2026-09-03: nothing signals an attached worker
/// when its cowork is killed — it dies on `SIGPIPE` at its NEXT WRITE, once the
/// parent's read ends have gone with the parent. A worker that sleeps quietly
/// survives an attached kill for as long as it stays quiet, so a control built
/// on one is not a control; it is a coin toss that usually lands the right way
/// up.
///
/// It needs the real binary because the claim is about a process dying and
/// another one arriving afterwards with nothing but the records to go on.
//: @use-case:dispatch.detach.a_worker_can_outlive_the_session_that_started_it
@Suite
struct AWorkerCanOutliveTheSessionThatStartedItJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A worker that says something every tenth of a second and leaves a trail.
    ///
    /// Three separate facts come off it: the pid, so the journey can look for
    /// the process; a tick per beat, so an ATTACHED worker meets its broken pipe
    /// promptly rather than whenever it next happens to speak; and a final line,
    /// so "it finished its work" is a thing the file says rather than something
    /// inferred from the process being gone.
    private func beatingWorker(recording pids: String, marker: String,
                               beats: Int = 40) -> String {
        """
        printf '%s\\n' "$$" > '\(pids)'
        i=0
        while [ $i -lt \(beats) ]; do
          printf 'tick %s\\n' "$i"
          printf 'tick %s\\n' "$i" >> '\(marker)'
          i=$((i+1))
          sleep 0.1
        done
        printf 'THE WORKER FINISHED\\n'
        printf 'THE WORKER FINISHED\\n' >> '\(marker)'
        """
    }

    private func marker(_ name: String) -> String { stage.path(name) }

    private func text(_ file: String) -> String {
        (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
    }

    /// Wait for a file to say something, or give up.
    private func saying(_ needle: String, in file: String,
                        within seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if text(file).contains(needle) { return true }
            usleep(20_000)
        }
        return text(file).contains(needle)
    }

    /// Start one dispatch, take cowork's own pid, then SIGKILL it.
    ///
    /// SIGKILL and not SIGTERM: a signal cowork can handle is a departure, and
    /// a departure drains its workers on purpose. The thing under test is what
    /// survives a cowork that got no chance to do anything at all.
    private func killingTheSessionAfterDispatching(
        _ arguments: [String: Any], environment: [String: String]
    ) throws -> (id: String, coworkPID: pid_t) {
        let ran = try conversing([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start", arguments) },
            { replies in .call(id: 3, "dispatch_status", ["id": identifier(replies[2])]) },
        ], environment: environment)
        let id = identifier(ran.replies[2])
        let server = try #require(ran.serverProcess,
                                  "the harness could not see the cowork it started")
        kill(server.processID, SIGKILL)
        return (id, server.processID)
    }

    private func backend(_ name: String, pids: String, marker: String) throws -> String {
        stage.backend(name, running: try stage.script(
            name, beatingWorker(recording: pids, marker: marker)))
    }

    // MARK: The survival, and its control

    @Test func `a detached worker outlives the cowork that started it and finishes its work`()
        throws {
        let pids = marker("detached-pids")
        let trail = marker("detached-trail")
        let environment = try stage.configured(
            try backend("beater", pids: pids, marker: trail))

        let started = try killingTheSessionAfterDispatching(
            ["intent": "a detached journey dispatch", "task": "beat", "backend": "beater",
             "workspace": NSNull(), "workers": "detached"],
            environment: environment)
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }

        // ALIVE with its cowork gone. This is the whole claim, and the control
        // below is what stops it being a claim about nothing.
        #expect(!stillRunning(started.coworkPID), "the cowork this journey killed is still here")
        #expect(stillRunning(worker),
                "the detached worker died with the session that started it")
        // AND IT FINISHES. Surviving the instant of the kill is not the same as
        // getting the work done: a worker whose output had nowhere to go would
        // still be alive right now and would never write another line.
        #expect(saying("THE WORKER FINISHED", in: trail, within: 20),
                "the detached worker survived and then never finished: \(text(trail))")
        _ = started
    }

    @Test func `the same worker dispatched attached dies with the session`() throws {
        // THE CONTROL. Same fixture, same kill, and the opposite outcome — a
        // build that detached everything passes the test above and fails here.
        let pids = marker("attached-pids")
        let trail = marker("attached-trail")
        let environment = try stage.configured(
            try backend("beater", pids: pids, marker: trail))

        let started = try killingTheSessionAfterDispatching(
            ["intent": "an attached journey dispatch", "task": "beat", "backend": "beater",
             "workspace": NSNull()],
            environment: environment)
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }
        _ = started

        // The worker's next write meets a pipe with no reader, and SIGPIPE is
        // at its default because the spawn resets dispositions. A beat is a
        // tenth of a second, so this is prompt rather than eventual.
        #expect(allGone([worker], within: 10),
                "an attached worker outlived its cowork: \(text(trail))")
        #expect(!text(trail).contains("THE WORKER FINISHED"),
                "the attached worker finished its work after its session died")
    }

    // MARK: A credentialled row, detached

    /// **The refusal that made the detached default useless.** Until
    /// 2026-09-03 any row carrying a credential was refused detachment, on the
    /// ground that a detached worker writes to a file nothing redacts. On the
    /// owner's machine that was every row that mattered. The boundary moved to
    /// the seal: the worker outlives its cowork like any other, and the value it
    /// echoed is replaced in what the next cowork serves.
    @Test func `a credentialled row detaches, survives, and what is served is redacted`() throws {
        let pids = marker("credited-pids")
        let trail = marker("credited-trail")
        let secret = "sk-fake-detached-journey-value-4c1d"
        var environment = try stage.configured(stage.creditedBackend(
            "credited", running: try stage.script("credited", """
            printf '%s\\n' "$$" > '\(pids)'
            printf 'before %s after\\n' "$\(RedactedCredential.destination)"
            printf 'THE WORKER FINISHED\\n'
            printf 'THE WORKER FINISHED\\n' >> '\(trail)'
            """)))
        environment[RedactedCredential.reference] = secret

        let started = try killingTheSessionAfterDispatching(
            ["intent": "a credited detached dispatch", "task": "echo", "backend": "credited",
             "workspace": NSNull(), "workers": "detached"],
            environment: environment)
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }
        #expect(saying("THE WORKER FINISHED", in: trail, within: 20),
                "the credentialled detached worker did not finish: \(text(trail))")
        #expect(allGone([worker], within: 10))

        let settled = try settling(started.id, environment: environment)
        #expect(settled.contains("state: succeeded"), "\(settled)")

        let output = try ask([.initialize, .initialized,
                              .call(id: 2, "dispatch_output",
                                    ["id": started.id, "source": "stdout"])],
                             environment: environment)
        let served = bytesServed(in: try #require(output[2]).text)
        #expect(!served.contains(secret), """
            the credential the worker echoed reached the sealed transcript through the \
            detached path. The ring never saw these bytes; the seal has to redact them.
            """)
        #expect(served.contains("before "), "the transcript around the value was lost")
        #expect(served.contains("THE WORKER FINISHED"))
    }

    /// The same claim through the DAEMON, which is what the owner actually
    /// runs. The direct cowork above resolves the credential from the source it
    /// holds; the daemon adopts before any session has attached and resolves
    /// from the configuration it established at start-up. A different line of
    /// code, so it gets its own proof.
    @Test func `the daemon that adopts a credentialled run redacts what it seals`() throws {
        let pids = marker("daemon-credited-pids")
        let trail = marker("daemon-credited-trail")
        let secret = "sk-fake-detached-daemon-value-9e2b"
        var environment = try stage.configured(stage.creditedBackend(
            "credited", running: try stage.script("credited", """
            printf '%s\\n' "$$" > '\(pids)'
            printf 'before %s after\\n' "$\(RedactedCredential.destination)"
            printf 'THE WORKER FINISHED\\n'
            printf 'THE WORKER FINISHED\\n' >> '\(trail)'
            """)))
        environment[RedactedCredential.reference] = secret
        defer { stopTheDaemon(servingIn: environment) }

        let started = try killingTheSessionAfterDispatching(
            ["intent": "a credited detached dispatch the daemon adopts", "task": "echo",
             "backend": "credited", "workspace": NSNull(), "workers": "detached"],
            environment: environment)
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }
        #expect(saying("THE WORKER FINISHED", in: trail, within: 20),
                "the credentialled detached worker did not finish: \(text(trail))")
        #expect(allGone([worker], within: 10))

        // A SHIM, which starts the daemon; the daemon adopts and seals the run.
        let session = try PostedClient(environment: environment, mode: "connect")
        defer { session.stop() }
        var status = ""
        let deadline = Date().addingTimeInterval(30)
        var call = 1
        while Date() < deadline {
            session.post(Message.call(id: call, "dispatch_status", ["id": started.id]))
            status = try #require(session.reply(to: call, within: 20)).text
            call += 1
            if !status.contains("state: running"), !status.contains("state: launching") { break }
            usleep(300_000)
        }
        #expect(status.contains("state: succeeded"), "\(status)")

        session.post(Message.call(id: call, "dispatch_output",
                                  ["id": started.id, "source": "stdout"]))
        let served = bytesServed(in: try #require(session.reply(to: call, within: 20)).text)
        #expect(!served.contains(secret), """
            the daemon sealed a credentialled detached run without redacting it. It adopts \
            before any session attaches, so the credential has to come from the \
            configuration it established at start-up.
            """)
        #expect(served.contains("before "), "the transcript around the value was lost")
        #expect(served.contains("THE WORKER FINISHED"))
    }

    // MARK: The adoption

    @Test func `the next cowork settles the detached run and serves its transcript`() throws {
        let pids = marker("adopt-pids")
        let trail = marker("adopt-trail")
        let environment = try stage.configured(
            try backend("beater", pids: pids, marker: trail))

        let started = try killingTheSessionAfterDispatching(
            ["intent": "an adopted journey dispatch", "task": "beat", "backend": "beater",
             "workspace": NSNull(), "workers": "detached"],
            environment: environment)
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }
        #expect(saying("THE WORKER FINISHED", in: trail, within: 20))
        // And gone, so the record the next cowork finds is one whose worker has
        // already ended — the case a poll can never observe and only the file
        // the wrapper wrote can answer.
        #expect(allGone([worker], within: 10))

        // A SECOND COWORK over the same records root, holding none of the
        // first's memory. It adopts on startup, reads the ending off the disk,
        // and settles through the ordinary path.
        let settled = try settling(started.id, environment: environment)
        #expect(settled.contains("state: succeeded"), """
            the adopted run did not reach its own terminal state: \(settled)
            """)
        #expect(settled.contains("workers: detached"),
                "the reply does not say how this worker was held: \(settled)")

        // AND ITS TRANSCRIPT, through the tool every other dispatch's is read
        // through. A caller must not be able to tell a detached transcript from
        // an attached one.
        let output = try ask([.initialize, .initialized,
                              .call(id: 2, "dispatch_output",
                                    ["id": started.id, "source": "stdout"])],
                             environment: environment)
        let reply = try #require(output[2]).text
        // DECODED, because that is how every transcript comes back: the bytes
        // are base64 in a `content:` field, so a worker's own output can never
        // be mistaken for a line of cowork's. Reading the envelope instead
        // would pass on a build that served an empty transcript.
        #expect(reply.contains("end: eof"), "the adopted transcript is not a complete suffix")
        #expect(bytesServed(in: reply).contains("THE WORKER FINISHED"), """
            the adopted run's transcript did not survive its cowork: \(reply)
            """)
        #expect(bytesServed(in: reply).contains("tick 0"),
                "the transcript starts after the worker's first words")
    }

    @Test func `a detached worker that fails is settled as failed`() throws {
        // The verdict is judged, not assumed. A build that settled every adopted
        // run as succeeded would pass the test above and fail here.
        let environment = try stage.configured(
            stage.backend("failer", running: try stage.script(
                "failer", "printf 'it went wrong\\n'; exit 3")))

        let started = try killingTheSessionAfterDispatching(
            ["intent": "a failing journey dispatch", "task": "fail", "backend": "failer",
             "workspace": NSNull(), "workers": "detached"],
            environment: environment)

        let settled = try settling(started.id, environment: environment)
        #expect(settled.contains("state: failed"), """
            a detached worker that exited 3 was not settled as failed: \(settled)
            """)
    }

    @Test func `a detached worker still running when the next cowork starts is observed to its end`()
        throws {
        // THE OTHER HALF OF ADOPTION, and the one the startup settle never
        // reaches: a worker still going when the next cowork arrives is watched
        // by it, through a poll, and settled when it ends. Without this the poll
        // loop has never run at all.
        let pids = marker("running-pids")
        let trail = marker("running-trail")
        let environment = try stage.configured(
            try backend("beater", pids: pids, marker: trail))

        let started = try killingTheSessionAfterDispatching(
            ["intent": "a still-running journey dispatch", "task": "beat", "backend": "beater",
             "workspace": NSNull(), "workers": "detached"],
            environment: environment)
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }
        // STILL GOING when the next cowork is asked — that is the precondition,
        // and asserting it is what stops this quietly becoming the test above.
        #expect(stillRunning(worker),
                "the worker had already finished, so this proves nothing the startup settle does not")

        let settled = try settling(started.id, environment: environment)
        #expect(settled.contains("state: succeeded"), """
            a worker still running at adoption was never observed to its end: \(settled)
            """)
        #expect(text(trail).contains("THE WORKER FINISHED"),
                "the worker did not finish while the adopting cowork watched it")
    }

    @Test func `an adopted worker's own statement outranks its exit code`() throws {
        // A worker that DECLARES it is blocked and then exits ZERO. Absent the
        // declaration a clean exit is `succeeded`, so an adopter that could not
        // reopen the channel would settle this run as a success — and the
        // caller would never learn the work stopped for want of a grant.
        //
        // The channel lives under the records store for a detached run, and the
        // secret it is sealed with is on the record, precisely so this read is
        // possible from a process that was not there.
        let declaring = """
        printf '%s' '{"stop":"blocked","reason":"THE WORKER SAID IT WAS BLOCKED",\
        "token":"'"$COWORK_DECLARE_TOKEN"'"}' > "$COWORK_DECLARE_PATH"
        exit 0
        """
        let environment = try stage.configured(
            stage.backend("declarer", running: try stage.script("declarer", declaring)))

        let started = try killingTheSessionAfterDispatching(
            ["intent": "a declaring journey dispatch", "task": "declare", "backend": "declarer",
             "workspace": NSNull(), "workers": "detached"],
            environment: environment)

        let settled = try settling(started.id, environment: environment)
        #expect(settled.contains("state: blocked"), """
            an adopted worker's own statement was lost, and its clean exit was published as a \
            success: \(settled)
            """)
        #expect(settled.contains("THE WORKER SAID IT WAS BLOCKED"),
                "the reason the worker gave did not survive the adoption: \(settled)")
    }

    @Test func `a detached worker past its bound is stopped by whoever finds it`() throws {
        // THE BOUND SURVIVES THE PROCESS THAT SET IT. A worker whose ceiling
        // passed while nobody was watching must not be granted the time its
        // supervisor's death happened to buy it — so the cowork that adopts it
        // stops it then, and says the run overran rather than that it failed.
        let pids = marker("bound-pids")
        let trail = marker("bound-trail")
        let environment = try stage.configured(
            stage.backend("beater", running: try stage.script(
                "bound-beater", beatingWorker(recording: pids, marker: trail, beats: 600)),
                ceilingSeconds: 1))

        let started = try killingTheSessionAfterDispatching(
            ["intent": "a bounded journey dispatch", "task": "beat", "backend": "beater",
             "workspace": NSNull(), "workers": "detached"],
            environment: environment)
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }
        // Past the ceiling, with nobody enforcing it — the state only a dead
        // supervisor can produce.
        Thread.sleep(forTimeInterval: 2)
        #expect(stillRunning(worker),
                "nothing was left running past its bound, so this proves nothing")

        let settled = try settling(started.id, environment: environment)
        #expect(settled.contains("state: timed_out"), """
            a worker past its ceiling was not stopped by the cowork that adopted it: \(settled)
            """)
        #expect(allGone([worker], within: 10),
                "the run was reported as timed out and the worker is still going")
    }

    @Test func `a detached worker can be cancelled by the cowork that adopted it`() throws {
        // CANCEL STILL REACHES IT. The worker leads its own session, so its pid
        // is its group and `killpg` reaches the whole tree exactly as it does
        // for an attached worker — from a process that never started it.
        let pids = marker("cancel-pids")
        let trail = marker("cancel-trail")
        let environment = try stage.configured(
            try backend("beater", pids: pids, marker: trail))

        let started = try killingTheSessionAfterDispatching(
            ["intent": "a cancelled journey dispatch", "task": "beat", "backend": "beater",
             "workspace": NSNull(), "workers": "detached"],
            environment: environment)
        let worker = try #require(processesRecorded(in: pids).first)
        defer { stopSurvivors([worker]) }
        #expect(stillRunning(worker))

        // ONE fresh cowork that adopts and then cancels in the same session:
        // adoption takes the record under this process's own epoch, so it is
        // this process that may settle it.
        let cancelled = try conversing([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_cancel", ["id": started.id]) },
        ], environment: environment).replies
        let reply = try #require(cancelled[2]).text
        #expect(reply.contains("state: cancelled"), """
            a detached worker could not be cancelled by the cowork that adopted it: \(reply)
            """)
        #expect(allGone([worker], within: 10),
                "the run was reported as cancelled and the worker is still going")
    }

    /// Ask a FRESH cowork about this dispatch until it stops saying `running`.
    ///
    /// Each ask is its own server, because that is the actor under test: the
    /// first one adopts on startup and settles when the worker ends, and a
    /// second one arriving later reads what it wrote. A settled record is not
    /// instantaneous — adoption starts an observer that polls — so this waits
    /// rather than asserting on the first answer, and reports the last one it
    /// got if it never settles.
    private func settling(_ id: String, environment: [String: String],
                          within seconds: TimeInterval = 30) throws -> String {
        let deadline = Date().addingTimeInterval(seconds)
        var last = ""
        while Date() < deadline {
            let replies = try ask([.initialize, .initialized,
                                   .call(id: 2, "dispatch_status", ["id": id])],
                                  environment: environment)
            last = replies[2].map { text(of: $0) } ?? last
            if !last.contains("state: running"), !last.contains("state: launching") {
                return last
            }
            usleep(300_000)
        }
        return last
    }

    /// The worker's own bytes, out of the envelope they are served in.
    private func bytesServed(in reply: String) -> String {
        guard let line = reply.split(separator: "\n", omittingEmptySubsequences: false)
            .first(where: { $0.hasPrefix("content: ") }),
            let bytes = Data(base64Encoded: String(line.dropFirst("content: ".count))) else {
            return ""
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func text(of reply: [String: Any]) -> String {
        (reply["content"] as? [[String: Any]])?
            .compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
    }
}
//: @use-case:end dispatch.detach.a_worker_can_outlive_the_session_that_started_it

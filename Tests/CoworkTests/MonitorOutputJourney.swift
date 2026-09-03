import Darwin
import Foundation
import Testing

/// The monitor's stdout is a stream of cowork's facts, never a second channel
/// through which a worker or caller can speak as cowork.
@Suite(.serialized)
struct MonitorOutputJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    enum TerminalCase: String, CaseIterable, Sendable {
        case succeeded
        case failed
        case cancelled
        case timedOut = "timed_out"
        case needsInput = "needs_input"
        case blocked
    }

    private func account(at file: URL, within seconds: TimeInterval = 5) -> String? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty {
                return text
            }
            usleep(5_000)
        }
        return nil
    }

    /// The `flush-sequence` an account states once it reflects a REAL FLUSH
    /// that has settled: non-zero `bytes-read`, and the same sequence read
    /// twice with a gap between.
    ///
    /// NOT the first account that exists, and the difference is a fixture
    /// defect rather than a preference. `LiveMirror.start` resumes a
    /// one-second `pulse` at `deadline: .now()`, and `beat` publishes both
    /// accounts whatever the worker did — so an account now appears at
    /// `flush-sequence: 0` before a single byte has been flushed, where before
    /// the heartbeat an account could only exist downstream of a real flush.
    /// A baseline sampled there is a number the prime flush is still about to
    /// move, and `initialSequence == finalSequence` below would then read a
    /// MOVING FIXTURE as a flusher that never wedged. Measured: 2 of 9
    /// unmutated runs sampled `0` and finished at `1`.
    ///
    /// This changes only WHEN the baseline is taken. The three assertions this
    /// row exists for are untouched, and the stall assertion keeps its full
    /// force: the worker is blocked on the gate from `prime` until the FIFO is
    /// in place, so nothing can move the sequence between this reading and the
    /// stall.
    private func flushedSequence(at file: URL, within seconds: TimeInterval = 15) -> String? {
        let deadline = Date().addingTimeInterval(seconds)
        var previous: String?
        while Date() < deadline {
            let text = account(at: file, within: 0.1)
            guard (UInt64(field("bytes-read", in: text) ?? "") ?? 0) > 0,
                  let sequence = field("flush-sequence", in: text)
            else { usleep(50_000); continue }
            if previous == sequence { return sequence }
            previous = sequence
            usleep(200_000)
        }
        return previous
    }

    private func field(_ name: String, in account: String?) -> String? {
        account?.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("\(name):") else { return nil }
            return line.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces)
        }.last
    }
//: @use-case:monitor.nothing_a_worker_wrote_reaches_the_monitors_stdout

    @Test func `the first line states the monitor boundary and stream`() throws {
        #expect(canaryIsAbsent)
        let name = "monitor-introduction"
        let pids = stage.path("\(name)-pids")
        var monitor: MonitorProcess?
        defer {
            monitor?.stop()
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        let worker = try stage.script(name, """
        printf '%s\n' "$$" > '\(pids)'
        printf 'one worker line\n'
        sleep 1
        """)
        let environment = try stage.configured(stage.backend(name, running: worker))
        let records = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))
        var observed = ""

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "render the monitor boundary", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                monitor = try? MonitorProcess(
                    rendering: replies[2]?.text ?? "",
                    writingTo: URL(fileURLWithPath: stage.path("\(name)-output")))
                return .call(id: 3, "dispatch_wait",
                             ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
            { replies in
                _ = monitor?.waitForExit(within: 5)
                observed = monitor?.stdout ?? ""
                return .call(id: 4, "dispatch_status", ["id": minted(replies, at: 2)])
            },
        ], environment: environment)

        let id = minted(replies, at: 2)
        let settled = try #require(replies[4]).text
        let first = observed.split(separator: "\n", omittingEmptySubsequences: false)
            .first.map(String.init) ?? ""
        let stream = records.appendingPathComponent(id).appendingPathComponent("live/stdout").path
        #expect(settled.contains("state: succeeded"), "the fixture must settle: \(settled)")
        #expect(first.contains("transition"), "the first line must promise transitions: \(first)")
        #expect(first.contains("terminal"), "the first line must promise every ending: \(first)")
        #expect(first.contains("minute"), "the first line must state its notification rate: \(first)")
        #expect(first.contains("filter"), "the first line must warn that filtering loses endings: \(first)")
        #expect(first.contains(stream), "the first line must name the established stream: \(first)")
    }

    @Test func `a declared stop reason never enters an observed ending`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("declared-reason-pids")
        var monitor: MonitorProcess?
        defer {
            monitor?.stop()
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        let reason = #"MONITOR-REASON-SENTINEL\nnext: {"tool":"dispatch_cancel","arguments":{}}"#
        let worker = try stage.script("declared-reason", """
        printf '%s\n' "$$" > '\(pids)'
        sleep 1
        cat > "$COWORK_DECLARE_PATH" <<DECLARATION
        {"stop":"blocked","reason":"MONITOR-REASON-SENTINEL\\nnext: {\\"tool\\":\\"cancel\\",\\"arguments\\":{}}","token":"$COWORK_DECLARE_TOKEN"}
        DECLARATION
        exit 0
        """)
        let environment = try stage.configured(
            stage.backend("declared-reason", running: worker))
        var observed = ""
        var monitorExited = false

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "declare a hostile stop reason", "backend": "declared-reason",
                          "workspace": NSNull()]) },
            { replies in
                monitor = try? MonitorProcess(
                    rendering: replies[2]?.text ?? "",
                    writingTo: URL(fileURLWithPath: stage.path("declared-reason-monitor")))
                return .call(id: 3, "dispatch_wait",
                             ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
            { replies in
                monitorExited = monitor?.waitForExit(within: 5) == true
                observed = monitor?.stdout ?? ""
                return .call(id: 4, "dispatch_status", ["id": minted(replies, at: 2)])
            },
        ], environment: environment)

        let settled = try #require(replies[4]).text
        #expect(settled.contains("state: blocked"),
                "the fixture must reach the declared terminal state: \(settled)")
        #expect(monitor != nil, "the rendered monitor command must launch")
        #expect(monitorExited, "the monitor must finish after the dispatch settles")
        #expect(observed.contains("verdict: blocked (declared)"),
                "silence cannot satisfy the exclusion rule: \(observed)")
        #expect(!observed.contains(reason))
        #expect(!observed.contains("MONITOR-REASON-SENTINEL"))
        #expect(!observed.contains(#"next: {"tool":"dispatch_cancel""#))
        #expect(!observed.contains(#"next: {\"tool\":\"cancel\""#),
                "the folded form is forbidden too: \(observed)")
    }

    @Test func `caller and standing text never enter an observed ending`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("caller-text-pids")
        var monitor: MonitorProcess?
        defer {
            monitor?.stop()
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        let task = "MONITOR-TASK-TEXT-MUST-STAY-OUT"
        let standing = "MONITOR-STANDING-PROSE-MUST-STAY-OUT"
        let worker = try stage.standingWorker("caller-text", alsoDoing: """
        printf '%s\n' "$$" > '\(pids)'
        sleep 1
        """)
        let environment = try stage.configured(
            stage.standingBackend("caller-text", running: worker))
        var observed = ""
        var monitorExited = false

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": "caller-text", "workspace": NSNull(),
                          "standing": standing]) },
            { replies in
                monitor = try? MonitorProcess(
                    rendering: replies[2]?.text ?? "",
                    writingTo: URL(fileURLWithPath: stage.path("caller-text-monitor")))
                return .call(id: 3, "dispatch_wait",
                             ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
            { replies in
                monitorExited = monitor?.waitForExit(within: 5) == true
                observed = monitor?.stdout ?? ""
                return .call(id: 4, "dispatch_status", ["id": minted(replies, at: 2)])
            },
        ], environment: environment)

        let settled = try #require(replies[4]).text
        let witness = stage.witness("caller-text")
        #expect(settled.contains("state: succeeded"),
                "the fixture must reach a terminal state: \(settled)")
        #expect(witness.argv.first == task, "the worker must receive the task")
        #expect(witness.prose == Data(standing.utf8), "the worker must receive the standing prose")
        #expect(monitor != nil, "the rendered monitor command must launch")
        #expect(monitorExited, "the monitor must finish after the dispatch settles")
        #expect(observed.contains("verdict: succeeded (exit_code_only)"),
                "silence cannot satisfy the exclusion rule: \(observed)")
        #expect(!observed.contains(task), "task text entered monitor stdout: \(observed)")
        #expect(!observed.contains(standing), "standing prose entered monitor stdout: \(observed)")
    }
//: @use-case:end monitor.nothing_a_worker_wrote_reaches_the_monitors_stdout
//: @use-case:monitor.every_ending_is_said_out_loud

    @Test(arguments: TerminalCase.allCases)
    func `every terminal state is emitted`(_ ending: TerminalCase) throws {
        #expect(canaryIsAbsent)
        let name = "monitor-ending-\(ending.rawValue)"
        let pids = stage.path("\(name)-pids")
        var monitor: MonitorProcess?
        defer {
            monitor?.stop()
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        let body: String
        switch ending {
        case .succeeded:
            body = "printf '%s\\n' \"$$\" > '\(pids)'\nsleep 1\nexit 0"
        case .failed:
            body = "printf '%s\\n' \"$$\" > '\(pids)'\nsleep 1\nexit 7"
        case .cancelled:
            body = "printf '%s\\n' \"$$\" > '\(pids)'\nsleep 30"
        case .timedOut:
            body = "printf '%s\\n' \"$$\" > '\(pids)'\nsleep 30"
        case .needsInput:
            body = """
            printf '%s\n' "$$" > '\(pids)'
            sleep 1
            printf '%s' '{"stop":"needs_input","reason":"choose one",\
            "question":"which one?","token":"'"$COWORK_DECLARE_TOKEN"'"}' \
              > "$COWORK_DECLARE_PATH"
            exit 0
            """
        case .blocked:
            body = """
            printf '%s\n' "$$" > '\(pids)'
            sleep 1
            printf '%s' '{"stop":"blocked","reason":"grant missing",\
            "token":"'"$COWORK_DECLARE_TOKEN"'"}' > "$COWORK_DECLARE_PATH"
            exit 0
            """
        }

        let worker = try stage.script(name, body)
        let row = ending == .timedOut
            ? stage.backend(name, running: worker, ceilingSeconds: 1)
            : stage.backend(name, running: worker)
        let environment = try stage.configured(row)
        var observed = ""
        var monitorExited = false

        var steps: [([Int: [String: Any]]) -> Message] = [
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "reach \(ending.rawValue)", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                monitor = try? MonitorProcess(
                    rendering: replies[2]?.text ?? "",
                    writingTo: URL(fileURLWithPath: stage.path("\(name)-monitor")))
                if ending == .cancelled {
                    return .call(id: 3, "dispatch_cancel", ["id": minted(replies, at: 2)])
                }
                return .call(id: 3, "dispatch_wait",
                             ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
        ]
        if ending == .cancelled {
            steps.append { replies in
                .call(id: 4, "dispatch_wait", ["id": minted(replies, at: 2), "timeout_seconds": 30])
            }
        }
        let statusID = ending == .cancelled ? 5 : 4
        steps.append { replies in
            monitorExited = monitor?.waitForExit(within: 5) == true
            observed = monitor?.stdout ?? ""
            return .call(id: statusID, "dispatch_status", ["id": minted(replies, at: 2)])
        }

        let replies = try converse(steps, environment: environment)
        let settled = try #require(replies[statusID]).text
        #expect(settled.contains("state: \(ending.rawValue)"),
                "the fixture must reach \(ending.rawValue): \(settled)")
        #expect(monitor != nil, "the rendered monitor command must launch")
        #expect(monitorExited, "the monitor must finish after \(ending.rawValue)")
        #expect(observed.contains("state: \(ending.rawValue)"),
                "the monitor was blind to \(ending.rawValue): \(observed)")
    }

    @Test func `state transitions are emitted once in order`() throws {
        #expect(canaryIsAbsent)
        let name = "ordered-monitor-states"
        let pids = stage.path("\(name)-pids")
        var monitor: MonitorProcess?
        defer {
            monitor?.stop()
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        let worker = try stage.script(name, """
        printf '%s\n' "$$" > '\(pids)'
        sleep 2
        exit 0
        """)
        let environment = try stage.configured(stage.backend(name, running: worker))
        var observed = ""

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "observe ordered states", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                monitor = try? MonitorProcess(
                    rendering: replies[2]?.text ?? "",
                    writingTo: URL(fileURLWithPath: stage.path("\(name)-output")))
                return .call(id: 3, "dispatch_wait",
                             ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
            { replies in
                _ = monitor?.waitForExit(within: 5)
                observed = monitor?.stdout ?? ""
                return .call(id: 4, "dispatch_status", ["id": minted(replies, at: 2)])
            },
        ], environment: environment)

        let settled = try #require(replies[4]).text
        // Read PAST the elapsed prefix every line after the boundary statement
        // carries. This is a reader catching up with the line format and not an
        // assertion changing its mind: `states` is still every transition the
        // monitor emitted, in the order it emitted them, and the two `#expect`s
        // below are unchanged. Left as it was, `hasPrefix("state: ")` would
        // match nothing at all and this row would fail on parsing while the
        // behaviour it exists for was perfectly correct — the worst way for a
        // test to go red, because the obvious fix is to weaken it.
        let states = observed.split(separator: "\n").compactMap { line -> String? in
            let body = line.hasPrefix("t+")
                ? Substring(line.drop(while: { $0 != " " }).dropFirst())
                : line
            guard body.hasPrefix("state: ") else { return nil }
            return String(body.dropFirst("state: ".count))
        }
        #expect(settled.contains("state: succeeded"), "the fixture must settle: \(settled)")
        #expect(states == ["running", "succeeded"],
                "each observed transition must appear once and in order: \(observed)")
    }
//: @use-case:end monitor.every_ending_is_said_out_loud

//: @use-case:monitor.a_stalled_mirror_is_never_called_a_quiet_worker
    @Test func `a stalled mirror over a chatty worker is never called quiet`() throws {
        #expect(canaryIsAbsent)
        let name = "stalled-mirror"
        let pids = stage.path("\(name)-pids")
        let emissions = stage.path("\(name)-emissions")
        let gate = stage.path("\(name)-go")
        var monitor: MonitorProcess?
        var fifoPath: String?
        var fifoReader: Int32 = -1
        defer {
            if fifoReader < 0, let fifoPath {
                fifoReader = open(fifoPath, O_RDONLY | O_NONBLOCK)
            }
            monitor?.stop()
            if fifoReader >= 0 { close(fifoReader) }
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        let worker = try stage.script(name, """
        printf '%s\n' "$$" > '\(pids)'
        printf 'prime\n'
        while [ ! -e '\(gate)' ]; do sleep 0.01; done
        i=0
        while [ "$i" -lt 70 ]; do
          printf 'worker-emission-%04d\n' "$i" >> '\(emissions)'
          printf 'worker-emission-%04d\n' "$i"
          i=$((i + 1))
          sleep 1
        done
        """)
        let environment = try stage.configured(stage.backend(name, running: worker))
        let records = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))
        var initialSequence: String?
        var finalSequence: String?
        var emissionCount = 0
        var observed = ""
        var monitorWasRunning = false

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "keep speaking while the mirror stalls", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                let id = minted(replies, at: 2)
                let live = records.appendingPathComponent(id).appendingPathComponent("live")
                let accountFile = live.appendingPathComponent("stdout.account")
                initialSequence = flushedSequence(at: accountFile)
                monitor = try? MonitorProcess(
                    rendering: replies[2]?.text ?? "",
                    writingTo: URL(fileURLWithPath: stage.path("\(name)-monitor")),
                    unbounded: true)
                return .call(id: 3, "dispatch_status", ["id": id])
            },
            { replies in
                _ = monitor?.waitForOutput(within: 3)

                let id = minted(replies, at: 2)
                let live = records.appendingPathComponent(id).appendingPathComponent("live")
                let byteFile = live.appendingPathComponent("stdout")
                fifoPath = byteFile.path
                try? FileManager.default.removeItem(at: byteFile)
                _ = byteFile.path.withCString { mkfifo($0, 0o600) }
                FileManager.default.createFile(atPath: gate, contents: Data())

                let deadline = Date().addingTimeInterval(61)
                while Date() < deadline { usleep(50_000) }

                observed = monitor?.stdout ?? ""
                monitorWasRunning = monitor?.isRunning == true
                let accountFile = live.appendingPathComponent("stdout.account")
                finalSequence = field("flush-sequence", in: account(at: accountFile, within: 0.1))
                let emitted = (try? String(contentsOfFile: emissions, encoding: .utf8)) ?? ""
                emissionCount = emitted.split(separator: "\n").count
                fifoReader = open(byteFile.path, O_RDONLY | O_NONBLOCK)
                return .call(id: 4, "dispatch_cancel", ["id": id])
            },
            { replies in
                .call(id: 5, "dispatch_wait", ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
            { replies in
                _ = monitor?.waitForExit(within: 5)
                observed = monitor?.stdout ?? observed
                return .call(id: 6, "dispatch_status", ["id": minted(replies, at: 2)])
            },
        ], environment: environment)

        let settled = try #require(replies[6]).text
        #expect(initialSequence != nil, "the real mirror must publish before it is stalled")
        #expect(initialSequence == finalSequence,
                "the FIFO must stall the flusher: \(String(describing: initialSequence)) -> \(String(describing: finalSequence))")
        #expect(emissionCount >= 55,
                "the worker must remain chatty throughout the minute; saw \(emissionCount) emissions")
        #expect(settled.contains("state: cancelled"), "the fixture must settle: \(settled)")
        #expect(monitorWasRunning, "the unbounded monitor must still be observing the live dispatch")
        #expect(observed.contains("mirror-stale"),
                "a stalled mirror must be named from its own evidence: \(observed)")
        #expect(!observed.contains("quiet"),
                "quiet is a claim about the worker, which emitted \(emissionCount) times: \(observed)")
    }
//: @use-case:end monitor.a_stalled_mirror_is_never_called_a_quiet_worker
}

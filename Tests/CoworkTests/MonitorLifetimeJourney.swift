//: @use-case:monitor.a_worker_can_be_watched_while_it_still_works
import Foundation
import Testing

/// The unbounded argv form is a lifecycle attachment, not a renamed timeout.
@Suite(.serialized)
struct MonitorLifetimeJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `an unbounded monitor outlives a minute and ends with its dispatch`() throws {
        #expect(canaryIsAbsent)
        let name = "unbounded-monitor"
        let pids = stage.path("\(name)-pids")
        let emissions = stage.path("\(name)-emissions")
        var monitor: MonitorProcess?
        defer {
            monitor?.stop()
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        let worker = try stage.script(name, """
        printf '%s\n' "$$" > '\(pids)'
        i=0
        while [ "$i" -lt 70 ]; do
          printf 'lifetime-emission-%04d\n' "$i" >> '\(emissions)'
          printf 'lifetime-emission-%04d\n' "$i"
          i=$((i + 1))
          sleep 1
        done
        """)
        let environment = try stage.configured(stage.backend(name, running: worker))
        var linesAtAttach = 0
        var linesAfterMinute = 0
        var emissionsAfterMinute = 0
        var runningAfterMinute = false
        var statusAfterMinute = ""
        var observed = ""
        var exitedAfterSettlement = false
        var exitStatus: Int32?

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "keep the monitor alive past its old bound", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                monitor = try? MonitorProcess(
                    rendering: replies[2]?.text ?? "",
                    writingTo: URL(fileURLWithPath: stage.path("\(name)-output")),
                    unbounded: true)
                _ = monitor?.waitForOutput(within: 3)
                linesAtAttach = monitor?.stdout.split(separator: "\n").count ?? 0

                let deadline = Date().addingTimeInterval(62)
                while Date() < deadline { usleep(50_000) }

                runningAfterMinute = monitor?.isRunning == true
                linesAfterMinute = monitor?.stdout.split(separator: "\n").count ?? 0
                let emitted = (try? String(contentsOfFile: emissions, encoding: .utf8)) ?? ""
                emissionsAfterMinute = emitted.split(separator: "\n").count
                return .call(id: 3, "dispatch_status", ["id": minted(replies, at: 2)])
            },
            { replies in
                statusAfterMinute = replies[3]?.text ?? ""
                return .call(id: 4, "dispatch_cancel", ["id": minted(replies, at: 2)])
            },
            { replies in
                .call(id: 5, "dispatch_wait", ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
            { replies in
                exitedAfterSettlement = monitor?.waitForExit(within: 5) == true
                observed = monitor?.stdout ?? ""
                exitStatus = monitor?.status
                return .call(id: 6, "dispatch_status", ["id": minted(replies, at: 2)])
            },
        ], environment: environment)

        let settled = try #require(replies[6]).text
        #expect(monitor != nil, "the unbounded form of the rendered command must launch")
        #expect(emissionsAfterMinute >= 55,
                "the worker must still be speaking after a minute; saw \(emissionsAfterMinute)")
        #expect(statusAfterMinute.contains("state: running"),
                "the dispatch itself must outlive the old bound: \(statusAfterMinute)")
        #expect(runningAfterMinute,
                "the monitor exited on a timer while its dispatch was still running")
        #expect(linesAfterMinute > linesAtAttach,
                "the monitor emitted nothing during the minute: \(linesAtAttach) -> \(linesAfterMinute)")
        #expect(settled.contains("state: cancelled"), "the fixture must settle: \(settled)")
        #expect(exitedAfterSettlement, "the monitor must end once the dispatch settles")
        // ONE, and this fixture CANCELS. The monitor's exit status now carries
        // the verdict rather than reporting only that the command itself ran, so
        // zero means `succeeded` and nothing else — a caller writing
        // `monitor && next` is entitled to have the `&&` mean what it reads
        // like. Measured on the binary before this change: succeeded, failed and
        // cancelled ALL exited zero, so this line used to pass for a reason that
        // had nothing to do with the ending. This is the agreed contract
        // arriving, not an assertion relaxed to fit a build.
        #expect(exitStatus == 1, "a cancelled dispatch is not a success")
        #expect(observed.contains("state: cancelled"),
                "the ending, not a timer, must be the monitor's last event: \(observed)")
    }

    @Test func `owner loss is reported without rewriting the record`() throws {
        #expect(canaryIsAbsent)
        let name = "monitor-owner-loss"
        let pids = stage.path("\(name)-pids")
        var monitor: MonitorProcess?
        defer {
            monitor?.stop()
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        let worker = try stage.script(name, loiteringWorker(recording: pids, seconds: 120))
        let environment = try stage.configured(stage.backend(name, running: worker))
        let records = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))

        // `converse` signals its cowork after the last reply. That is the owner
        // loss under test: no drain, no reconciliation, and the worker remains.
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "leave an unreconciled running record", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                monitor = try? MonitorProcess(
                    rendering: replies[2]?.text ?? "",
                    writingTo: URL(fileURLWithPath: stage.path("\(name)-output")),
                    unbounded: true)
                return .call(id: 3, "dispatch_status", ["id": minted(replies, at: 2)])
            },
        ], environment: environment)

        let id = minted(replies, at: 2)
        let running = try #require(replies[3]).text
        let record = recordFile(of: id, under: records)
        let before = try Data(contentsOf: record)
        let monitorExited = monitor?.waitForExit(within: 5) == true
        let observed = monitor?.stdout ?? ""
        let exitStatus = monitor?.status
        let after = try Data(contentsOf: record)
        let orphans = processesRecorded(in: pids)

        #expect(running.contains("state: running"),
                "the owner must leave a live, unreconciled record: \(running)")
        #expect(orphans.contains(where: stillRunning),
                "the worker must outlive the owner for owner loss to be real")
        #expect(monitor != nil, "the unbounded form of the rendered command must launch")
        #expect(monitorExited, "an owner-loss exit must leave no monitor process")
        #expect(exitStatus.map { $0 != 0 } == true, "owner loss exits non-zero")
        #expect(observed.contains("unreconciled"),
                "the monitor must name exactly what owner loss establishes: \(observed)")
        #expect(!observed.contains("state: failed"))
        #expect(!observed.contains("verdict: failed"),
                "owner loss establishes no worker outcome: \(observed)")
        #expect(after == before, "the monitor is a reader and must not reconcile the record")
    }
}
//: @use-case:end monitor.a_worker_can_be_watched_while_it_still_works

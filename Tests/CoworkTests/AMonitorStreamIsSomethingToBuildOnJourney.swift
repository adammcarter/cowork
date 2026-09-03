import Darwin
import Foundation
import Testing

// ─────────────────────────────────────────────────────────────────────────────
//  THE STREAM IS THE PRODUCT
// ─────────────────────────────────────────────────────────────────────────────
//
// A panel, a status bar, a shell script, an app: each wants this command's facts
// at a different rate, in a different subset, in a shape it can read. Building
// one of those into cowork would bake one opinion into the only surface anybody
// has. So the knobs go on the stream and the consumers get built on top.
//
//   --every <duration>     how often progress is stated      (default 60s)
//   --include <classes>    which progress facts are stated   (default all)
//   --emit text|jsonl      how they are encoded              (default text)
//
// THE GUARANTEE UNDER ALL THREE. The stream's first line tells its reader never
// to filter it or an ending can be lost — and `--include` is a filter. The
// vocabulary it selects from therefore names PROGRESS only, and no spelling of
// it can silence an ending, a verdict, a fault, or the demand a waiting worker
// makes of its caller. The rows below prove that by asking for nothing at all
// and still being told how the work ended.
//
// Every row drives the SHIPPED argv command against a REAL guardian and reads
// only what the command put on its stdout.
@Suite(.serialized)
struct AMonitorStreamIsSomethingToBuildOnJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func lines(_ observed: String) -> [String] {
        observed.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    /// Every line that is one of cowork's dated statements, rather than the
    /// unprefixed boundary line above them.
    private func dated(_ observed: String) -> [String] {
        lines(observed).filter { $0.hasPrefix("t+") }
    }

    /// One JSON object per line, decoded. A line that is not an object fails the
    /// row rather than being skipped — "mostly parseable" is the property this
    /// encoding exists to rule out.
    private func objects(_ observed: String) throws -> [[String: Any]] {
        try lines(observed).map { line in
            let data = Data(line.utf8)
            let decoded = try? JSONSerialization.jsonObject(with: data)
            return try #require(decoded as? [String: Any], """
                every line of a jsonl stream must be one object, and this one is \
                not: \(line)
                """)
        }
    }

//: @use-case:monitor.progress_is_stated_at_the_cadence_the_caller_asked_for
    /// A minute is right for a durable log and far too slow for anything with a
    /// person in front of it. The default is unchanged; asking is what moves it.
    ///
    /// Asserted as a COUNT over a measured window rather than as an interval
    /// between two lines: an interval assertion on a one-second cadence is a
    /// scheduling-jitter test, and the property here is that a caller who asked
    /// for a second gets many statements where the default gets none.
    @Test func `a caller who asks for a second is told something every second`() throws {
        #expect(canaryIsAbsent)
        let name = "stream-cadence"
        let pids = stage.path("\(name)-pids")
        var fast: MonitorProcess?
        var slow: MonitorProcess?
        defer {
            fast?.stop()
            slow?.stop()
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        let worker = try stage.script(name, """
        printf '%s\n' "$$" > '\(pids)'
        sleep 20
        """)
        let environment = try stage.configured(stage.backend(name, running: worker))
        var quick = ""
        var ordinary = ""

        _ = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "be watched at two cadences", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                let rendering = replies[2]?.text ?? ""
                fast = try? MonitorProcess(
                    rendering: rendering,
                    writingTo: URL(fileURLWithPath: stage.path("\(name)-fast")),
                    unbounded: true, asking: ["--every", "1s"])
                slow = try? MonitorProcess(
                    rendering: rendering,
                    writingTo: URL(fileURLWithPath: stage.path("\(name)-slow")),
                    unbounded: true)
                let deadline = Date().addingTimeInterval(6)
                while Date() < deadline { usleep(100_000) }
                quick = fast?.stdout ?? ""
                ordinary = slow?.stdout ?? ""
                return .call(id: 3, "dispatch_cancel", ["id": minted(replies, at: 2)])
            },
            { replies in
                .call(id: 4, "dispatch_wait", ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
        ], environment: environment)

        // The two monitors watched the SAME dispatch over the same six seconds,
        // so the only difference between these numbers is what was asked for.
        let quickProgress = dated(quick).filter { $0.contains("no output yet") }
        let ordinaryProgress = dated(ordinary).filter { $0.contains("no output yet") }
        #expect(quickProgress.count >= 3, """
            a second's cadence over six seconds must state progress several \
            times; saw \(quickProgress.count): \(quick)
            """)
        #expect(ordinaryProgress.isEmpty, """
            the default cadence is a minute and must not have stated progress \
            inside six seconds — a build that ignored `--every` would look \
            identical to one that honoured it if this were not asserted: \(ordinary)
            """)
        // The header is stated whatever the cadence: it is not progress.
        #expect(dated(quick).contains { $0.contains("state: running") })
        #expect(dated(ordinary).contains { $0.contains("state: running") })
    }
//: @use-case:end monitor.progress_is_stated_at_the_cadence_the_caller_asked_for

//: @use-case:monitor.no_selection_a_caller_can_make_silences_an_ending
    /// The row that makes `--include` safe to have at all.
    ///
    /// A caller asks for NOTHING — every progress class off — and is still told
    /// the state it reached, the verdict, the containment, the settlement and
    /// where to read the answer. There is no spelling of this flag that silences
    /// any of them, because the vocabulary it selects from has no word for one.
    @Test func `a caller who asks for no progress at all is still told how it ended`() throws {
        #expect(canaryIsAbsent)
        let name = "stream-endings-survive"
        let pids = stage.path("\(name)-pids")
        var monitor: MonitorProcess?
        defer {
            monitor?.stop()
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        // LONG ENOUGH THAT PROGRESS WOULD BE STATED, which is the whole of what
        // makes the two negative assertions below mean anything. Measured: with
        // a one-second worker this row passed against a build that ignored the
        // selection entirely, because the dispatch ended before any progress was
        // due — a test that holds only while the thing it forbids could not have
        // happened anyway.
        let worker = try stage.script(name, """
        printf '%s\n' "$$" > '\(pids)'
        printf 'a line the caller asked not to hear about\n'
        sleep 5
        """)
        let environment = try stage.configured(stage.backend(name, running: worker))
        var observed = ""
        var status: Int32?

        _ = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "end while nobody wants progress", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                monitor = try? MonitorProcess(
                    rendering: replies[2]?.text ?? "",
                    writingTo: URL(fileURLWithPath: stage.path("\(name)-monitor")),
                    unbounded: true, asking: ["--include", "none", "--every", "1s"])
                _ = monitor?.waitForExit(within: 30)
                observed = monitor?.stdout ?? ""
                status = monitor?.status
                return .call(id: 3, "dispatch_wait",
                             ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
        ], environment: environment)

        for ending in ["state: succeeded", "verdict: succeeded", "containment:",
                       "settlement:", "next: "] {
            #expect(observed.contains(ending), """
                `--include none` selects no PROGRESS and may not silence \
                `\(ending)` — a flag that could is a flag that lets somebody \
                build a monitor which misses the one thing a monitor is for: \
                \(observed)
                """)
        }
        #expect(status == 0, "the ending still decides the status: \(String(describing: status))")

        // AND THE PROGRESS GENUINELY WAS SILENCED, asserted as a whitelist of
        // keys rather than as an absence of two known phrases. Measured: the
        // phrase form passed against a build ignoring the selection entirely,
        // because a worker that writes immediately produces `output:` rather than
        // `no output yet` and neither forbidden phrase ever appeared. A
        // prohibition naming the shapes it happens to know is a prohibition the
        // next shape walks through.
        let permitted: Set<String> = ["dispatch", "backend", "bound", "state", "verdict",
                                      "containment", "settlement", "capture", "next"]
        let keys = dated(observed).map { line -> String in
            let body = String(line.drop(while: { $0 != " " }).dropFirst())
            return body.firstIndex(of: ":").map { String(body[body.startIndex..<$0]) } ?? body
        }
        #expect(keys.allSatisfy(permitted.contains), """
            `--include none` selects no progress, so every line here must be a \
            header fact or part of the ending; saw \(Set(keys).subtracting(permitted)): \
            \(observed)
            """)
    }
//: @use-case:end monitor.no_selection_a_caller_can_make_silences_an_ending

//: @use-case:monitor.a_selection_narrows_progress_to_the_classes_asked_for
    /// Asking for one class gets that class and not the others.
    @Test func `asking for output alone leaves the mirror's own vocabulary out`() throws {
        #expect(canaryIsAbsent)
        let name = "stream-one-class"
        let pids = stage.path("\(name)-pids")
        var monitor: MonitorProcess?
        defer {
            monitor?.stop()
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        let worker = try stage.script(name, """
        printf '%s\n' "$$" > '\(pids)'
        sleep 8
        """)
        let environment = try stage.configured(stage.backend(name, running: worker))
        var observed = ""

        _ = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "be watched for one class", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                monitor = try? MonitorProcess(
                    rendering: replies[2]?.text ?? "",
                    writingTo: URL(fileURLWithPath: stage.path("\(name)-monitor")),
                    unbounded: true, asking: ["--include", "output", "--every", "1s"])
                let deadline = Date().addingTimeInterval(4)
                while Date() < deadline { usleep(100_000) }
                observed = monitor?.stdout ?? ""
                return .call(id: 3, "dispatch_cancel", ["id": minted(replies, at: 2)])
            },
            { replies in
                .call(id: 4, "dispatch_wait", ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
        ], environment: environment)

        #expect(observed.contains("no output yet"), """
            the class that WAS asked for must still arrive, or this row would \
            pass against a build that silenced everything: \(observed)
            """)
        #expect(!observed.contains("mirror-stale"), "the mirror class was not asked for: \(observed)")
    }
//: @use-case:end monitor.a_selection_narrows_progress_to_the_classes_asked_for

//: @use-case:monitor.the_same_facts_are_offered_as_objects_a_program_can_read
    /// The encoding a consumer builds on: one self-describing object per line,
    /// carrying the same facts the prose carries.
    ///
    /// Including the BOUNDARY STATEMENT, which is the line most easily left out
    /// of a second encoding — and it is the one line whose whole job is to tell
    /// its reader not to filter the stream. Telling only the humans would be
    /// telling the wrong reader.
    @Test func `every line is one object, and the ending carries its verdict as fields`() throws {
        #expect(canaryIsAbsent)
        let name = "stream-jsonl"
        let pids = stage.path("\(name)-pids")
        var monitor: MonitorProcess?
        defer {
            monitor?.stop()
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }

        let worker = try stage.script(name, """
        printf '%s\n' "$$" > '\(pids)'
        printf 'JSONL-WORKER-SAID-THIS\n'
        sleep 1
        """)
        let environment = try stage.configured(stage.backend(name, running: worker))
        var observed = ""
        var status: Int32?

        _ = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "be read by a program", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                monitor = try? MonitorProcess(
                    rendering: replies[2]?.text ?? "",
                    writingTo: URL(fileURLWithPath: stage.path("\(name)-monitor")),
                    unbounded: true, asking: ["--emit", "jsonl", "--every", "1s"])
                _ = monitor?.waitForExit(within: 30)
                observed = monitor?.stdout ?? ""
                status = monitor?.status
                return .call(id: 3, "dispatch_wait",
                             ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
        ], environment: environment)

        let decoded = try objects(observed)
        #expect(decoded.count >= 5, "a whole watch is more than a line or two: \(observed)")

        // Line one is the control statement, as an object.
        let boundary = try #require(decoded.first)
        #expect(boundary["event"] as? String == "monitor")
        #expect((boundary["note"] as? String)?.contains("do not filter this stream") == true, """
            the one line whose job is to tell a reader not to filter must be \
            told to THIS reader too: \(observed)
            """)

        // Every other line is dated and names what happened.
        for object in decoded.dropFirst() {
            #expect(object["t"] is Double || object["t"] is Int, """
                every statement carries its own elapsed clock, or a consumer \
                cannot tell a fresh line from an old one: \(object)
                """)
            #expect(object["event"] is String, "every statement names its event: \(object)")
        }

        // The ending's facts are FIELDS, not prose a consumer has to parse back.
        let verdict = try #require(decoded.first { $0["event"] as? String == "verdict" })
        #expect(verdict["verdict"] as? String == "succeeded")
        #expect(verdict["strength"] is String, "the strength travels with the verdict: \(verdict)")
        let ending = try #require(decoded.first {
            ($0["event"] as? String) == "state" && ($0["state"] as? String) == "succeeded"
        })
        #expect(ending["state"] as? String == "succeeded")
        #expect(status == 0)

        // NOTHING THE WORKER WROTE IS HERE. A second encoding is exactly where
        // that stance would be lost, because an object invites a `body` field
        // and nobody would notice it arriving.
        #expect(!observed.contains("JSONL-WORKER-SAID-THIS"), """
            this command reports on a worker and never for it, in either \
            encoding: \(observed)
            """)
    }
//: @use-case:end monitor.the_same_facts_are_offered_as_objects_a_program_can_read
}

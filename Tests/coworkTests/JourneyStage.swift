import Foundation

/// A private world for one journey: its own configuration, its own records, and
/// somewhere to leave the scripts its workers run.
///
/// Shared rather than copied into each suite because the parts that must be
/// right are the same every time — a records path that is never the user's own,
/// and a worker written as a FILE rather than as a line of shell inside a TOML
/// string. The second is the one that keeps biting: a script quoted twice, once
/// for TOML and once for `sh -c`, is a journey whose failures are about
/// quoting rather than about cowork.
struct JourneyStage {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("journey-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// A worker, as a shell script. It is handed the task as `$1`, because
    /// `argv[0]` is the interpreter and `$0` is the script itself.
    func script(_ name: String, _ body: String) throws -> String {
        let file = root.appendingPathComponent("\(name).sh")
        try body.write(to: file, atomically: true, encoding: .utf8)
        return file.path
    }

    /// A file the stage owns, for a worker to write to or a journey to read.
    func path(_ name: String) -> String {
        root.appendingPathComponent(name).path
    }

    /// A backend row naming a script. Every value is a bare path, so nothing
    /// here needs a TOML escape.
    func backend(_ name: String, running script: String) -> String {
        """
        [cli.\(name)]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"

        """
    }

    /// The same, under a ceiling. Named separately so a row that does not want
    /// one cannot acquire a short deadline by copying a helper.
    func backend(_ name: String, running script: String, ceilingSeconds: Int) -> String {
        backend(name, running: script) + """
        timeout_seconds = \(ceilingSeconds)

        """
    }

    /// The environment a client starts cowork with, given these backends.
    func configured(_ backends: String) throws -> [String: String] {
        let configuration = root.appendingPathComponent("config.toml")
        try backends.write(to: configuration, atomically: true, encoding: .utf8)
        return ["COWORK_CONFIG": configuration.path,
                "COWORK_RECORDS": root.appendingPathComponent("dispatches").path]
    }
}

// MARK: Reading what a worker said

/// What a status put under `--- stdout ---`, without the lines around it.
///
/// Journeys assert on what the worker produced, and a status carries cowork's
/// own lines above it. Matching against the whole rendering would let a
/// journey pass on a word that came from cowork rather than from the worker.
func spokenOnStdout(_ status: String) -> String {
    guard let start = status.range(of: "--- stdout ---\n") else { return "" }
    let rest = status[start.upperBound...]
    guard let end = rest.range(of: "\n--- stderr ---") else {
        return String(rest)
    }
    return String(rest[..<end.lowerBound])
}

// MARK: Watching for a process that should not be there

/// Whether a process exists at all — not whether it is ours, and not whether it
/// is healthy. Signal zero asks the kernel the only question that matters after
/// a cancellation: is anything still there?
func stillRunning(_ pid: pid_t) -> Bool {
    kill(pid, 0) == 0 || errno == EPERM
}

/// Every process a worker wrote down for us, once the file has something in it.
///
/// Read with a deadline because a journey that reads the file too early sees an
/// empty list and concludes, wrongly, that there was never anything to survive.
func processesRecorded(in file: String, within seconds: TimeInterval = 15) -> [pid_t] {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if let text = try? String(contentsOfFile: file, encoding: .utf8) {
            let pids = text.split(separator: "\n").compactMap { pid_t($0.trimmingCharacters(
                in: .whitespaces)) }
            if !pids.isEmpty { return pids }
        }
        usleep(5000)
    }
    return []
}

/// Whether every one of these processes has gone, allowing for the moment
/// between a signal being delivered and the kernel reaping the process.
func allGone(_ pids: [pid_t], within seconds: TimeInterval = 10) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if pids.allSatisfy({ !stillRunning($0) }) { return true }
        usleep(10000)
    }
    return false
}

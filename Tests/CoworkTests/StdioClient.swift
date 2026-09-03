import Darwin
import Foundation

/// One JSON-RPC message to send.
enum Message {
    case request(id: Int, method: String, params: [String: Any] = [:])
    /// A notification CARRIES PARAMETERS. `notifications/initialized` has none,
    /// which is why this went years without them; `notifications/cancelled`
    /// names the request it abandons, and a notification type that could not
    /// say which one would make the whole of cancellation untestable.
    case notification(method: String, params: [String: Any] = [:])

    /// The handshake every session opens with.
    static var initialize: Message { .request(
        id: 1, method: "initialize",
        params: ["protocolVersion": "2025-06-18",
                 "capabilities": [:],
                 "clientInfo": ["name": "tests", "version": "1"]]) }

    /// The notification a client sends once the handshake is answered. Without
    /// it the server is within its rights to answer nothing else.
    static var initialized: Message { .notification(method: "notifications/initialized") }

    static func call(id: Int, _ tool: String, _ arguments: [String: Any]) -> Message {
        .request(id: id, method: "tools/call",
                 params: ["name": tool, "arguments": arguments])
    }

    var line: [String: Any] {
        switch self {
        case let .request(id, method, params):
            ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        case let .notification(method, params):
            params.isEmpty
                ? ["jsonrpc": "2.0", "method": method]
                : ["jsonrpc": "2.0", "method": method, "params": params]
        }
    }
}

enum ClientError: Error, CustomStringConvertible {
    case binaryNotFound(searched: [String])
    case badReply(String)

    var description: String {
        switch self {
        case let .binaryNotFound(searched):
            "the built cowork binary is not where the tests look: \(searched)"
        case let .badReply(line):
            "a reply that is not a JSON-RPC object: \(line)"
        }
    }
}

/// Writing to a cowork that has already left must fail, not kill the tests.
///
/// A journey that makes cowork refuse its configuration — exit 78, before a
/// single tool is served — leaves this side holding a pipe with no reader. The
/// next write raises SIGPIPE, whose default action terminates the process, and
/// the process here is the whole test bundle: one journey about a bad config
/// takes every other journey with it, and the run reports a signal rather than
/// a failure.
///
/// Ignored once, so the write returns EPIPE instead and the journey fails on
/// what it was actually asserting. Xcode's runner masks this for us; `swift
/// test` does not, which is the only reason it was ever invisible.
private let sigpipeIgnoredOnce: Void = {
    signal(SIGPIPE, SIG_IGN)
}()

/// Where the built executable is, whether Xcode or SwiftPM built it.
///
/// Reachable from the whole suite rather than this file, because a journey that
/// needs its own session shape — one that posts a request and carries on rather
/// than waiting for the answer — still has to start the SAME binary. A second
/// spelling of where that is would be a suite able to disagree with itself about
/// what it was testing.
func coworkBinary() throws -> URL {
    _ = sigpipeIgnoredOnce
    let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // CoworkTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // the package root

    // Xcode puts products beside the test bundle; SwiftPM puts them in .build.
    let candidates = [
        Bundle(for: BundleAnchor.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("cowork"),
        packageRoot.appendingPathComponent(".build/debug/cowork"),
    ]
    guard let binary = candidates.first(where: {
        FileManager.default.isExecutableFile(atPath: $0.path)
    }) else {
        throw ClientError.binaryNotFound(searched: candidates.map(\.path))
    }
    return binary
}

/// Only here so `Bundle(for:)` has a class to locate the test bundle by.
private final class BundleAnchor: NSObject {}

/// What the reader thread has picked up so far.
private final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var ended = false

    func append(_ chunk: Data) { lock.withLock { buffer.append(chunk) } }
    func finish() { lock.withLock { ended = true } }

    /// Everything since the last call, and whether the pipe has closed.
    func take() -> (Data, Bool) {
        lock.withLock {
            defer { buffer = Data() }
            return (buffer, ended)
        }
    }

    /// Whether stdout has closed, WITHOUT consuming what is buffered.
    ///
    /// Asked after the conversation, where the answer decides whether a status
    /// is kept or thrown away, and `take()` there would swallow a reply nobody
    /// had read yet.
    var hasEnded: Bool { lock.withLock { ended } }
}

/// What one run of the server came to.
struct Outcome {
    /// Each reply keyed by request id — the `result` object, or the `error`
    /// object when there is one.
    let replies: [Int: [String: Any]]
    /// How the process ended. `nil` when it was still running and had to be
    /// terminated, which is the normal case for a server that behaved.
    let exitStatus: Int32?
    /// Server-to-client notifications, in arrival order — a method and no id.
    /// Empty unless something asked for them, which today means a caller that
    /// sent a `progressToken`.
    var notifications: [[String: Any]] = []
    /// What cowork wrote to STANDARD ERROR, when the caller asked for it.
    ///
    /// Empty unless `capturingStandardError` was set, because the default is
    /// still `/dev/null` and changing that for a hundred journeys at once would
    /// be a harness change nobody asked for.
    ///
    /// It exists because a REFUSAL is not a reply. Cowork that will not serve a
    /// project exits 78 before the first tool, and the only thing it says on the
    /// way out goes here — so a journey asserting "refused, and it named what
    /// was wrong" has nothing to read without it.
    var standardError: String = ""
    /// Cowork's own kernel identity, observed by the journey harness while the
    /// real server process is alive. Optional so every existing client path
    /// keeps its old behaviour; only journeys about the accepting process read
    /// it.
    var serverProcess: ServerProcessObservation? = nil
}

/// Cowork's pid and exact kernel start pair, read independently of anything
/// cowork writes into a dispatch record.
struct ServerProcessObservation: Equatable {
    let processID: pid_t
    let startedAtSeconds: Int64
    let startedAtMicroseconds: Int64
}

private func observeServerProcess(_ process: Process) -> ServerProcessObservation? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    let processID = process.processIdentifier
    guard proc_pidinfo(processID, PROC_PIDTBSDINFO, 0, &info, size) == size else {
        return nil
    }
    return ServerProcessObservation(
        processID: processID,
        startedAtSeconds: Int64(info.pbi_start_tvsec),
        startedAtMicroseconds: Int64(info.pbi_start_tvusec))
}

/// A standard-error pipe, drained on its own thread.
///
/// DRAINED rather than read to EOF, and the difference is load-bearing twice
/// over: a pipe nobody reads fills and blocks the writer, and a worker that
/// inherited cowork's stderr keeps the write end open long after cowork has
/// gone — so a read-to-EOF would hang the suite on exactly the journeys that
/// need this most.
private final class Diagnostics {
    let pipe = Pipe()
    private let received = Received()
    private var text = ""

    init() {
        let received = received
        let handle = pipe.fileHandleForReading
        let reader = Thread {
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { received.finish(); return }
                received.append(chunk)
            }
        }
        reader.start()
    }

    /// Everything written so far, waiting briefly for the last of it.
    ///
    /// A process writes its complaint and exits; the reader thread appends a
    /// moment later. Reading immediately after the reap would race that, and a
    /// journey that failed because it looked too early would be a failure about
    /// the harness.
    func settled(within seconds: TimeInterval = 2) -> String {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            let (chunk, ended) = received.take()
            if !chunk.isEmpty { text += String(decoding: chunk, as: UTF8.self) }
            if ended { break }
            usleep(2000)
        }
        let (last, _) = received.take()
        if !last.isEmpty { text += String(decoding: last, as: UTF8.self) }
        return text
    }
}

/// The same conversation, through the SHIM and whatever daemon is serving.
///
/// It is the only harness that drives cowork the way a client actually does,
/// and every journey that uses it names its own `COWORK_CONFIG` — which is what
/// gives it a socket, a lock and a daemon of its own, and keeps it off the one
/// serving the person running the suite.
func attaching(
    _ steps: [([Int: [String: Any]]) -> Message],
    environment: [String: String],
    currentDirectory: String? = nil,
    draining settling: TimeInterval = 0
) throws -> Outcome {
    try session(steps, environment: environment, inheriting: true,
                currentDirectory: currentDirectory, capturingStandardError: true,
                thenClosingInput: false, draining: settling, mode: "connect")
}

/// Runs the built `cowork` and returns only its replies — the common case.
func ask(
    _ messages: [Message],
    environment: [String: String] = [:]
) throws -> [Int: [String: Any]] {
    try run(messages, environment: environment).replies
}

/// Runs the built `cowork`, sending each step only once every earlier request
/// has been answered, and hands each step the replies so far.
///
/// It exists because `dispatch` answers while the worker is still going: the
/// identifier it returns is what the NEXT call has to name, and a client that
/// wrote every message up front could not use it. One session throughout, so
/// the process that started the worker is the one that supervises it — asking
/// a second process about a dispatch the first was still running would be
/// asking about work whose owner had just been taken away.
func converse(
    _ steps: [([Int: [String: Any]]) -> Message],
    environment: [String: String] = [:],
    inheriting: Bool = true,
    currentDirectory: String? = nil
) throws -> [Int: [String: Any]] {
    try session(steps, environment: environment, inheriting: inheriting,
                currentDirectory: currentDirectory, capturingStandardError: false,
                thenClosingInput: false).replies
}

/// The same conversation, keeping what cowork said to NOBODY IN PARTICULAR.
///
/// `converse` throws the notifications away, and for most journeys that is
/// right: a server-to-client notification answers no request and belongs to no
/// step. A journey about cowork's own diagnostics has nothing else to read —
/// the whole feature is messages with no id.
///
/// `draining` is the other half. The read loop only parses bytes while it is
/// waiting for a reply, so a notification cowork sends a moment AFTER the last
/// answer is never taken off the pipe at all. A settling pass at the end is
/// what makes "cowork said this" a question about cowork rather than about
/// which of two writes happened to win. It defaults to nothing, so no existing
/// journey pays for it.
func conversing(
    _ steps: [([Int: [String: Any]]) -> Message],
    environment: [String: String] = [:],
    draining settling: TimeInterval = 0
) throws -> Outcome {
    try session(steps, environment: environment, inheriting: true,
                currentDirectory: nil, capturingStandardError: false,
                thenClosingInput: false, draining: settling)
}

/// The same conversation, from a named WORKING DIRECTORY, keeping whatever
/// cowork said on its way out.
///
/// A project's own `cowork.toml` is found relative to the directory the server
/// was started in, and every journey before this one started cowork wherever the
/// test bundle happened to be — so no journey in this suite could see a project
/// file at all. The exit status and the diagnostic travel back because a project
/// cowork refuses never answers a tool: the refusal IS the observable, and it is
/// on stderr and in the status.
func conversing(
    in currentDirectory: String,
    _ steps: [([Int: [String: Any]]) -> Message],
    environment: [String: String] = [:]
) throws -> Outcome {
    try session(steps, environment: environment, inheriting: true,
                currentDirectory: currentDirectory, capturingStandardError: true,
                thenClosingInput: false)
}

/// The same conversation, ended the way a real client ends one: by closing the
/// pipe and leaving.
///
/// It exists because what cowork does on the way out is a behaviour in its own
/// right — it drains every worker it is holding — and nothing can watch that
/// happen without an EOF and a wait for the exit status. `converse` terminates
/// the server instead, which is the opposite of the thing under test: a signal
/// runs none of the departure.
func drain(
    _ steps: [([Int: [String: Any]]) -> Message],
    environment: [String: String] = [:]
) throws -> Outcome {
    try session(steps, environment: environment, inheriting: true,
                currentDirectory: nil, capturingStandardError: false,
                thenClosingInput: true)
}

/// One session, shared by both. A second copy of the framing and the reader
/// thread would be a harness that can disagree with itself about what cowork
/// said, which is the one thing a journey must never have to consider.
private func session(
    _ steps: [([Int: [String: Any]]) -> Message],
    environment: [String: String],
    inheriting: Bool,
    currentDirectory: String?,
    capturingStandardError: Bool,
    thenClosingInput: Bool,
    draining settling: TimeInterval = 0,
    mode: String = "stdio"
) throws -> Outcome {
    let cowork = Process()
    cowork.executableURL = try coworkBinary()
    // THE MODE IS NAMED. A bare invocation is the shim now — it would find or
    // START the one cowork on this machine, which is the owner's, and file this
    // journey's work into somebody else's records root. `stdio` is what these
    // journeys have always driven: one session, on this process's own pipes,
    // sharing nothing with anybody.
    cowork.arguments = [mode]
    // Not inheriting is how a daemon is started — launchd hands a process
    // almost nothing — and a worker launched from there must still be given a
    // coherent environment rather than an empty one.
    cowork.environment = inheriting
        ? ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        : environment
    // WHERE cowork is started. A real client starts one per project and the
    // project directory is that client's cwd; a journey that never set it could
    // not put a `cowork.toml` anywhere cowork would look.
    if let currentDirectory {
        cowork.currentDirectoryURL = URL(fileURLWithPath: currentDirectory)
    }

    let stdin = Pipe(), stdout = Pipe()
    cowork.standardInput = stdin
    cowork.standardOutput = stdout
    let diagnostics = capturingStandardError ? Diagnostics() : nil
    cowork.standardError = diagnostics?.pipe ?? FileHandle.nullDevice
    try cowork.run()
    let serverProcess = observeServerProcess(cowork)

    // Read on another thread, for the reason `run` gives: `availableData`
    // blocks, so a deadline checked around it could never fire.
    let received = Received()
    let reader = Thread {
        while true {
            let chunk = stdout.fileHandleForReading.availableData
            if chunk.isEmpty { received.finish(); return }
            received.append(chunk)
        }
    }
    reader.start()

    var replies: [Int: [String: Any]] = [:]
    /// Server-to-client notifications, in arrival order. Kept rather than
    /// discarded because a progress heartbeat is the thing under test in its own
    /// journey, and a harness that threw them away could not see it.
    var notifications: [[String: Any]] = []
    var buffer = Data()
    /// Everything complete in `chunk`, filed as an answer or as a notification.
    ///
    /// A closure rather than the same twelve lines twice, because the settling
    /// pass below has to read exactly the way the waiting loop does: two
    /// spellings of "what came off the pipe" is a harness that can disagree
    /// with itself about what cowork said.
    func absorb(_ chunk: Data) throws {
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let reply = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !reply.isEmpty else { continue }
            guard let object = try JSONSerialization.jsonObject(with: reply) as? [String: Any]
            else { throw ClientError.badReply(String(decoding: reply, as: UTF8.self)) }
            // A server-to-client NOTIFICATION: a method and no id. It is not
            // an answer to anything, so it cannot be filed as one — and
            // throwing on it would make every journey that sends a
            // progressToken fail for a reason about the harness rather than
            // about cowork.
            if object["id"] == nil, object["method"] is String {
                notifications.append(object)
                continue
            }
            guard let answered = object["id"] as? Int
            else { throw ClientError.badReply(String(decoding: reply, as: UTF8.self)) }
            replies[answered] = object["result"] as? [String: Any]
                ?? object["error"] as? [String: Any]
        }
    }
    for step in steps {
        let message = step(replies)
        var line = try JSONSerialization.data(withJSONObject: message.line)
        line.append(0x0A)
        // The THROWING write, deliberately. `FileHandle.write(_:)` raises an
        // Objective-C exception when the reader has gone, and an uncaught one
        // aborts the whole test bundle — so a journey whose cowork refused its
        // configuration would kill every other journey instead of failing.
        // Here a departed reader is an ordinary error, and the journey goes on
        // to assert what it came to assert.
        try? stdin.fileHandleForWriting.write(contentsOf: line)
        // A notification is answered by nothing, so there is nothing to wait
        // for. Waiting anyway would spend the whole deadline on every one.
        guard case let .request(id, _, _) = message else { continue }

        let deadline = Date().addingTimeInterval(30)
        while replies[id] == nil, Date() < deadline {
            let (chunk, ended) = received.take()
            if chunk.isEmpty {
                if ended { break }
                usleep(2000)
                continue
            }
            try absorb(chunk)
        }
    }

    // The settling pass: everything cowork said after the last answer, for a
    // journey that asked for it. Nothing waits on a reply here, so the deadline
    // is spent rather than raced — which is why it is opt-in.
    if settling > 0 {
        let settled = Date().addingTimeInterval(settling)
        while Date() < settled {
            let (chunk, ended) = received.take()
            if chunk.isEmpty {
                if ended { break }
                usleep(5000)
                continue
            }
            try absorb(chunk)
        }
    }

    guard thenClosingInput else {
        // A server still running was BEHAVING, and is stopped rather than
        // reported — that is what `nil` has always meant here. One that had
        // already left did so for a reason of its own, and losing that status
        // is losing the whole of what a refused project looks like.
        //
        // STDOUT EOF IS THE DECISION, AND `isRunning` IS NOT. A child closes
        // its pipes as it dies but stays `isRunning` until it has been reaped,
        // so sampling liveness the instant EOF arrives lands inside a window —
        // microseconds unloaded, far wider on a busy machine — where the server
        // has already refused and is not yet reaped. Reading `isRunning` there
        // terminates a dying server and reports `nil`, discarding the very 78 a
        // refusal exists to produce. Measured: the A13 project-file journey
        // passed 20 times alone and failed once inside a full-suite run, with
        // its stderr line present and nothing served — the refusal had happened
        // and only the status was lost.
        //
        // So EOF means on its way out, and the wait costs microseconds. It is
        // the rule the closing-input path below already uses, for this reason.
        let leftAlone = received.hasEnded || !cowork.isRunning
        if !leftAlone { cowork.terminate() }
        cowork.waitUntilExit()
        return Outcome(replies: replies,
                       exitStatus: leftAlone ? cowork.terminationStatus : nil,
                       notifications: notifications,
                       standardError: diagnostics?.settled() ?? "",
                       serverProcess: serverProcess)
    }

    // EOF, and then patience. Cowork ends every worker it is holding before it
    // goes, so leaving takes as long as the slowest of them takes to stop —
    // and a status read here rather than after the exit would be read from a
    // store still being written.
    try? stdin.fileHandleForWriting.close()
    let departure = Date().addingTimeInterval(30)
    while cowork.isRunning, Date() < departure { usleep(5000) }
    // A server still running at the deadline did NOT drain, and saying so as a
    // missing status is what tells that apart from one that exited badly.
    let left = !cowork.isRunning
    if !left { cowork.terminate() }
    cowork.waitUntilExit()
    return Outcome(replies: replies, exitStatus: left ? cowork.terminationStatus : nil,
                   notifications: notifications,
                   standardError: diagnostics?.settled() ?? "",
                   serverProcess: serverProcess)
}

/// Runs the built `cowork`, sends `messages`, and reports what came back and
/// how it ended.
func run(
    _ messages: [Message],
    environment: [String: String] = [:]
) throws -> Outcome {
    let cowork = Process()
    cowork.executableURL = try coworkBinary()
    // THE MODE IS NAMED. A bare invocation is the shim now — it would find or
    // START the one cowork on this machine, which is the owner's, and file this
    // journey's work into somebody else's records root. `stdio` is what these
    // journeys have always driven: one session, on this process's own pipes,
    // sharing nothing with anybody.
    cowork.arguments = ["stdio"]
    cowork.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }

    let stdin = Pipe(), stdout = Pipe()
    cowork.standardInput = stdin
    cowork.standardOutput = stdout
    cowork.standardError = FileHandle.nullDevice
    try cowork.run()

    for message in messages {
        var line = try JSONSerialization.data(withJSONObject: message.line)
        line.append(0x0A)
        // The THROWING write, deliberately. `FileHandle.write(_:)` raises an
        // Objective-C exception when the reader has gone, and an uncaught one
        // aborts the whole test bundle — so a journey whose cowork refused its
        // configuration would kill every other journey instead of failing.
        // Here a departed reader is an ordinary error, and the journey goes on
        // to assert what it came to assert.
        try? stdin.fileHandleForWriting.write(contentsOf: line)
    }

    // Read until every request has an answer, rather than closing stdin and
    // reading to EOF: cowork shuts down when its input closes, and messages
    // still in flight go unanswered. Waiting for the replies we asked for is
    // also what makes a missing one a hang the deadline catches, rather than a
    // silently empty result.
    var replies: [Int: [String: Any]] = [:]
    var pending = Set(messages.compactMap { message -> Int? in
        if case let .request(id, _, _) = message { return id } else { return nil }
    })

    // Read on another thread. `availableData` blocks until bytes arrive or the
    // pipe closes, so a deadline checked around it cannot fire while it waits —
    // a server that stays alive and says nothing would hang the suite forever
    // instead of failing. The deadline belongs where it can actually expire.
    let received = Received()
    let reader = Thread {
        while true {
            let chunk = stdout.fileHandleForReading.availableData
            if chunk.isEmpty { received.finish(); return }
            received.append(chunk)
        }
    }
    reader.start()

    var buffer = Data()
    var notifications: [[String: Any]] = []
    var ended = false
    let deadline = Date().addingTimeInterval(30)
    while !pending.isEmpty, Date() < deadline {
        let (chunk, endedValue) = received.take()
        ended = endedValue
        if chunk.isEmpty {
            if ended { break }
            usleep(2000)
            continue
        }
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !line.isEmpty else { continue }
            guard let reply = try JSONSerialization.jsonObject(with: line) as? [String: Any]
            else { throw ClientError.badReply(String(decoding: line, as: UTF8.self)) }
            // A notification, not an answer: a method and no id. See `session`.
            if reply["id"] == nil, reply["method"] is String {
                notifications.append(reply)
                continue
            }
            guard let id = reply["id"] as? Int
            else { throw ClientError.badReply(String(decoding: line, as: UTF8.self)) }
            replies[id] = reply["result"] as? [String: Any] ?? reply["error"] as? [String: Any]
            pending.remove(id)
        }
    }

    // A server that exited on its own keeps the status that says why. One still
    // running was behaving, and is stopped rather than reported.
    //
    // `ended` is stdout EOF, and it is the whole decision. A child that closed
    // its pipes IS on its way out, so waiting for the reap is right and costs
    // microseconds — that wait is what keeps the 78 of a refused configuration
    // instead of reporting a server we had to stop. A child whose stdout is
    // still open is resident and never going to exit on its own, so waiting ten
    // seconds to discover that establishes nothing. Every journey used to pay
    // that ten seconds, which was almost the entire suite.
    let exitedAlone: Bool
    if ended {
        cowork.waitUntilExit()
        exitedAlone = true
    } else {
        exitedAlone = false
        cowork.terminate()
        cowork.waitUntilExit()
    }
    return Outcome(replies: replies, exitStatus: exitedAlone ? cowork.terminationStatus : nil,
                   notifications: notifications)
}

// MARK: Reading a tool result

extension [String: Any] {
    /// The text a tool answered with, however many content blocks it used.
    var text: String {
        guard let content = self["content"] as? [[String: Any]] else { return "" }
        return content.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    var isError: Bool { self["isError"] as? Bool ?? false }

    var toolNames: [String] {
        guard let tools = self["tools"] as? [[String: Any]] else { return [] }
        return tools.compactMap { $0["name"] as? String }
    }

    func tool(_ name: String) -> [String: Any]? {
        (self["tools"] as? [[String: Any]])?.first { $0["name"] as? String == name }
    }
}

// MARK: A session a journey can walk away from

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
final class PostedClient {
    private let cowork = Process()
    private let input = Pipe()
    private let answers = Answers()

    /// The cowork this client is talking to — a session on its own pipes, or a
    /// shim standing in for one.
    var processID: pid_t { cowork.processIdentifier }

    /// Hang up the way a client does: close what it was writing, and nothing
    /// else. What the far side does about that is the fact under test.
    func hangUp() {
        try? input.fileHandleForWriting.close()
    }

    /// Whether the cowork is still a process, asked without waiting on it.
    var isRunning: Bool { cowork.isRunning }

    /// `mode` is how a journey chooses between one session on these pipes and
    /// one session ATTACHED to the cowork serving this configuration. It
    /// defaults to `stdio`, so no journey acquires a daemon by accident.
    init(environment: [String: String], mode: String = "stdio") throws {
        cowork.executableURL = try coworkBinary()
    // THE MODE IS NAMED. A bare invocation is the shim now — it would find or
    // START the one cowork on this machine, which is the owner's, and file this
    // journey's work into somebody else's records root. `stdio` is what these
    // journeys have always driven: one session, on this process's own pipes,
    // sharing nothing with anybody.
        cowork.arguments = [mode]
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

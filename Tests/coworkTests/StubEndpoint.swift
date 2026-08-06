import Foundation

/// An OpenAI-compatible endpoint a journey owns outright, start to finish.
///
/// Every endpoint journey needs a server that answers EXACTLY what the journey
/// says and records EXACTLY what reached it. The second half is not a
/// convenience: "the task never left the machine" is a claim about the wire,
/// and the only thing that can settle it is a listener that was there, was
/// reachable, and saw nothing.
///
/// ```
///   /bin/sh + nc          a canned response on stdin, the request on stdout.
///                         no scripting language: /usr/bin/python3's xcrun
///                         shim injects SDKROOT and CPATH into a child, and a
///                         harness that changes the environment it is
///                         measuring has already produced one false positive
///                         in this repo.
///
///   AN EPHEMERAL PORT     reserved by binding zero and reading back what the
///                         kernel chose. Never 8062: a journey that leaned on
///                         the omlx server on this machine would pass here and
///                         nowhere else, and would be measuring somebody
///                         else's model.
/// ```
///
/// One connection, deliberately. This slice sends exactly one request, so a
/// stub that served two could not tell "cowork retried" from "cowork asked
/// once" — and the retry is the thing several rows forbid.
final class StubEndpoint {
    /// The port the kernel handed out, and the only one this stub ever holds.
    let port: Int
    private let script: String
    private let log: String
    /// Whatever the shell or `nc` complained about. Kept rather than discarded,
    /// because a stub that failed to bind and a stub that bound and was never
    /// contacted produce the same empty request log, and only this tells them
    /// apart.
    private let faults: String
    private let server = Process()
    private var started = false

    /// A stub that produces `producing` on its standard output the moment
    /// something connects.
    ///
    /// The producer is shell rather than a string of HTTP because the
    /// interesting responses are not one write: a body that stops halfway, a
    /// reply held back until after a cancellation, a body far larger than
    /// anything that should be buffered.
    init(_ stage: JourneyStage, named name: String, producing producer: String) throws {
        port = try reservedPort()
        log = stage.path("\(name)-request.log")
        faults = stage.path("\(name)-endpoint.err")
        script = try stage.script("\(name)-endpoint", """
        \(producer) | nc -l 127.0.0.1 \(port) > "\(log)"
        """)
    }

    /// The common case: one whole HTTP response, written once and sent whole.
    convenience init(_ stage: JourneyStage, named name: String, replying response: String) throws {
        let body = stage.path("\(name)-response.http")
        try response.write(toFile: body, atomically: true, encoding: .utf8)
        try self.init(stage, named: name, producing: "cat \"\(body)\"")
    }

    /// The same response, held back until `afterSeconds` have passed.
    ///
    /// What a provider still generating looks like from here — and the only way
    /// to make a cancellation and a response race in a fixed order.
    convenience init(_ stage: JourneyStage, named name: String, replying response: String,
                     afterSeconds delay: Int) throws {
        let body = stage.path("\(name)-response.http")
        try response.write(toFile: body, atomically: true, encoding: .utf8)
        try self.init(stage, named: name, producing: "{ sleep \(delay); cat \"\(body)\"; }")
    }

    /// Bring the listener up and do not return until the kernel says it is
    /// bound.
    ///
    /// Without the wait, a journey that meant to prove "cowork refused before
    /// contacting anything" would pass on a stub that had not finished starting
    /// — the loudest possible false positive, and the one this whole file
    /// exists to make impossible.
    func start() throws {
        server.executableURL = URL(fileURLWithPath: "/bin/sh")
        server.arguments = [script]
        FileManager.default.createFile(atPath: faults, contents: nil)
        server.standardInput = FileHandle.nullDevice
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle(forWritingAtPath: faults) ?? FileHandle.nullDevice
        try server.run()
        started = true
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, !isListening(on: port) { usleep(5000) }
    }

    /// Whether anything is bound to this port right now.
    ///
    /// Asked without connecting, because this stub serves one connection and a
    /// probe that used it up would leave the real request refused — a transport
    /// fault the journey would report as cowork's.
    var isUp: Bool { isListening(on: port) }

    /// What to quote when the stub itself is what went wrong.
    var trouble: String {
        let complaint = (try? String(contentsOfFile: faults, encoding: .utf8)) ?? ""
        let open = shellOut("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)"])
        return "port \(port), listening \(isUp), sh running \(server.isRunning), "
            + "sockets \(open.prefix(300)), said: \(complaint.prefix(200))"
    }

    /// Every byte that reached the endpoint. Empty while nothing has.
    var received: String {
        (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
    }

    /// The listener, and the `nc` underneath it. Killed by the port it holds,
    /// because `nc` is the shell's child rather than the process this object
    /// started: terminating the shell alone would leave a listener behind and
    /// the next journey's ephemeral port could land on it.
    func stop() {
        guard started else { return }
        started = false
        if server.isRunning { server.terminate() }
        let pkill = Process()
        pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        pkill.arguments = ["-f", "nc -l 127.0.0.1 \(port)"]
        pkill.standardOutput = FileHandle.nullDevice
        pkill.standardError = FileHandle.nullDevice
        try? pkill.run()
        pkill.waitUntilExit()
        server.waitUntilExit()
    }

    deinit { stop() }
}

/// A port nothing is using, chosen by the kernel rather than by a number
/// somebody typed. A fixed port makes two journeys running together fight over
/// one listener, and the loser reports a transport fault as cowork's.
private func reservedPort() throws -> Int {
    let handle = socket(AF_INET, SOCK_STREAM, 0)
    guard handle >= 0 else { throw StubFault.noPort }
    defer { close(handle) }
    var wanted = sockaddr_in()
    wanted.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    wanted.sin_family = sa_family_t(AF_INET)
    wanted.sin_port = 0
    wanted.sin_addr.s_addr = inet_addr("127.0.0.1")
    let bound = withUnsafePointer(to: &wanted) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(handle, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard bound == 0 else { throw StubFault.noPort }
    var given = sockaddr_in()
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let named = withUnsafeMutablePointer(to: &given) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            getsockname(handle, $0, &length)
        }
    }
    guard named == 0 else { throw StubFault.noPort }
    return Int(UInt16(bigEndian: given.sin_port))
}

enum StubFault: Error, CustomStringConvertible {
    case noPort

    var description: String {
        switch self {
        case .noPort: "no ephemeral port could be reserved for a stub endpoint"
        }
    }
}

/// Whether anything holds this port open for connections.
///
/// `lsof` rather than `netstat`, and that is a measurement rather than a
/// preference: `netstat -an` returns NOTHING from inside a test bundle on this
/// platform — zero bytes, no error — while `lsof` reports the listener
/// correctly. A readiness probe that silently always says "not up" is the worst
/// possible harness, because it turns every journey into a five-second wait and
/// then a failure about the stub rather than about cowork.
///
/// Asked without connecting, because this stub serves ONE connection and a
/// probe that used it up would leave the real request refused — a transport
/// fault the journey would then report as cowork's.
private func isListening(on port: Int) -> Bool {
    !shellOut("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN"]).isEmpty
}

/// One command's standard output, or nothing. A helper rather than three
/// copies, because every one of these is asked the same way and a second
/// spelling would be a probe that can disagree with the readiness wait.
private func shellOut(_ path: String, _ arguments: [String]) -> String {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    guard (try? task.run()) != nil else { return "" }
    let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    return String(decoding: bytes, as: UTF8.self)
}

// MARK: The responses a journey stages

/// One whole HTTP/1.1 response, with the length the body actually has.
///
/// Computed rather than written, because a wrong `Content-Length` is a
/// transport fault dressed as a dialect one — and one journey here stages that
/// deliberately, which only means anything while every other response is
/// honest.
func httpResponse(_ status: Int, _ reason: String, body: String,
                  headers extra: [String] = []) -> String {
    let lines = ["HTTP/1.1 \(status) \(reason)",
                 "Content-Type: application/json",
                 "Content-Length: \(body.utf8.count)",
                 "Connection: close"] + extra
    return lines.joined(separator: "\r\n") + "\r\n\r\n" + body
}

/// The body every OpenAI-compatible server sends for a finished completion.
func completionBody(saying content: String, finishing finish: String = "stop") -> String {
    """
    {"id":"cmpl-red","object":"chat.completion","model":"qwen",\
    "choices":[{"index":0,"message":{"role":"assistant","content":"\(content)"},\
    "finish_reason":"\(finish)"}]}
    """
}

/// The response the golden path stages: 200, one plain assistant answer, `stop`.
func completionResponse(saying content: String, finishing finish: String = "stop",
                        status: Int = 200, reason: String = "OK") -> String {
    httpResponse(status, reason, body: completionBody(saying: content, finishing: finish))
}

// MARK: The configuration an endpoint dispatch is named from

extension JourneyStage {
    /// A file declaring one CLI backend and one endpoint provider, so every
    /// journey here can compare the two kinds side by side in one station.
    ///
    /// The CLI row is not decoration: several rows below claim an endpoint
    /// dispatch is answered by `status`, `list` and `output` exactly as a CLI
    /// one is, and a station holding only endpoints has nothing to be exactly
    /// like.
    func endpointConfigured(
        provider: String = "omlx",
        port: Int,
        credential: String? = nil,
        profiles: String = ""
    ) throws -> [String: String] {
        try configured("""
        [cli.local]
        executable = "/bin/sh"
        args = ["-c", "printf 'a local worker ran'", "{task}"]
        task_delivery = "argv"

        [provider.\(provider)]
        base_url = "http://127.0.0.1:\(port)"
        \(credential.map { "credential = \"\($0)\"" } ?? "")

        \(profiles)
        """)
    }
}

// MARK: Driving one endpoint dispatch

/// Dispatch `task` to `backend` and read the status the ending produced.
///
/// One session throughout, for the reason `converse` gives: the process that
/// started the dispatch is the one supervising it, and asking a second process
/// about live work would be asking about work whose owner had just gone.
func endpointEnding(
    task: String,
    backend: String,
    in environment: [String: String],
    waitingSeconds: Int = 25
) throws -> (id: String, status: String, dispatchWasRefused: Bool) {
    var refused = false
    let replies = try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch",
                     ["task": task, "backend": backend, "workspace": NSNull()]) },
        { replies in
            refused = replies[2]?.isError ?? false
            return .call(id: 3, "wait", ["id": replies[2]?.text ?? "",
                                         "timeout_seconds": waitingSeconds])
        },
    ], environment: environment)
    return (id: replies[2]?.text ?? "", status: replies[3]?.text ?? "",
            dispatchWasRefused: refused)
}

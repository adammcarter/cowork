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
/// One connection by default, and that default is load-bearing: a journey
/// proving "the task never left the machine" needs a listener whose single
/// connection is still there afterwards.
///
/// It is also, for exactly one claim, the wrong shape. `nc -l` serves one
/// connection and exits, so a retry cowork made would be met by a refused
/// connection and never appear in the log at all — an assertion that the log
/// holds one request could not fail however many times cowork asked. A stub
/// that must be able to SEE a second request takes `servingUpTo:` and relists
/// that many times. Bounded rather than endless: an unbounded loop respawns
/// `nc` faster than teardown can kill it and leaves a listener on a port the
/// next journey's kernel may hand out again.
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
    /// A file that does not exist until teardown. The producer polls for it, so
    /// an orphan left behind by a killed pipeline stops within one poll instead
    /// of finishing all six hundred of its sleeps.
    private let halt: String
    private let server = Process()
    private var started = false

    /// A stub that produces `producing` on its standard output the moment
    /// something connects.
    ///
    /// The producer is shell rather than a string of HTTP because the
    /// interesting responses are not one write: a body that stops halfway, a
    /// reply held back until after a cancellation, a body far larger than
    /// anything that should be buffered.
    init(_ stage: JourneyStage, named name: String, producing producer: String,
         servingUpTo connections: Int = 1) throws {
        port = try reservedPort()
        log = stage.path("\(name)-request.log")
        faults = stage.path("\(name)-endpoint.err")
        halt = stage.path("\(name)-halt")
        // The log is created up front and every serving appends to it, so a
        // second connection ADDS to what the first recorded rather than
        // replacing it. A truncating redirect inside the loop would hide the
        // very retry the loop exists to catch.
        // `before` is the log's size as it stands when this serving begins, taken
        // in the PARENT shell strictly before the pipeline exists, so a producer
        // that gates on the request can tell its own arrival from what earlier
        // connections left behind. The producer subshell inherits it.
        script = try stage.script("\(name)-endpoint", """
        : > "\(log)"
        served=0
        while [ $served -lt \(connections) ] && [ ! -f "\(halt)" ]; do
          before=$(wc -c < "\(log)")
          \(producer) | nc -l 127.0.0.1 \(port) >> "\(log)"
          served=$((served+1))
        done
        """)
    }

    /// The common case: one whole HTTP response, sent once the request is in.
    ///
    /// **Answering only after the request has arrived is not politeness, it is
    /// the difference between a stub and a fixture that no server could be.**
    /// `cat body | nc -l` writes the whole response the instant the connection
    /// is accepted — before the client has sent a byte. Against a 4xx or 5xx
    /// that is a final status arriving mid-upload, and CFNetwork abandons the
    /// upload rather than finish writing a body nobody will read. The request
    /// line and headers land; the BODY never does, and six arms of the
    /// acceptance-order journey then fail their anti-vacuity guard while every
    /// assertion about cowork's behaviour passes.
    ///
    /// It reads as cowork failing to send the task. It is the fixture answering
    /// a question it had not been asked. The same gate the delayed variant uses
    /// fixes it: wait for the request log to GROW, then reply.
    ///
    /// Growth, not emptiness. The log accumulates across connections on purpose
    /// — a truncating redirect would hide the very retry the loop exists to
    /// catch — so `[ -s "$log" ]` is already satisfied when the second serving
    /// starts, and every connection after the first answers before its client
    /// has sent a byte. Measured on a faithful reproduction: connection one's
    /// first response byte at 2.04s against a request sent at 2.01s, connection
    /// two's at 0.02s against a request not yet sent. The reply is then no
    /// evidence that the request was recorded, and a journey reading the
    /// accumulated capture races `nc`'s append to it — the LAST connection's
    /// being the one exposed, because the shell waits for the whole pipeline
    /// before it relists.
    ///
    /// Gating on growth past `before` restores, for every connection, the
    /// property this comment already claimed. It is a happens-before through
    /// the filesystem rather than a poll or a clock: shape *k*'s response
    /// cannot be written until shape *k*'s bytes are in the log.
    ///
    /// **The gate is bounded and interruptible, and both halves were paid for.**
    /// The first spelling was `until …; do sleep 0.02; done` with no ceiling,
    /// which is correct for every journey where the request arrives and a CPU
    /// bomb for every journey where it does not — a refusal test, by design,
    /// never sends one. Fifty wakeups a second, forever, surviving the test, the
    /// run and the session: 163 of these were found alive at once, the oldest
    /// after 21 hours, together burning three cores. A shell blocked in a
    /// foreground loop also defers SIGTERM, so teardown could not reach them.
    /// Hence the ceiling, the calmer interval, and the trap.
    convenience init(_ stage: JourneyStage, named name: String, replying response: String,
                     servingUpTo connections: Int = 1) throws {
        let body = stage.path("\(name)-response.http")
        try response.write(toFile: body, atomically: true, encoding: .utf8)
        let requestLog = stage.path("\(name)-request.log")
        let haltFile = stage.path("\(name)-halt")
        try self.init(stage, named: name, producing: """
        { trap 'exit 0' TERM INT
          n=0
          until [ $(wc -c < "\(requestLog)") -gt $before ] || [ -f "\(haltFile)" ] || [ $n -ge 600 ]; do sleep 0.1; n=$((n+1)); done
          cat "\(body)"; }
        """, servingUpTo: connections)
    }

    /// The same response, held back until `afterSeconds` have passed SINCE THE
    /// REQUEST ARRIVED.
    ///
    /// What a provider still generating looks like from here — and the only way
    /// to make a cancellation and a response race in a fixed order.
    ///
    /// Timed from the request and not from the launch, which was a real flake
    /// rather than a tidy-up: `{ sleep 6; cat body; }` starts its clock when the
    /// shell starts, so a journey that spends four seconds building a station
    /// and connecting finds the answer already buffered in the pipe and
    /// delivered the instant it connects. The cancellation then loses a race the
    /// journey staged in the other order, and the failure reports as cowork
    /// promoting a late response — the exact behaviour under test, wrong.
    ///
    /// The gate is the request log: `nc` writes what arrives straight through
    /// with no buffering, so a non-empty log means the request is IN, and the
    /// delay starts there.
    convenience init(_ stage: JourneyStage, named name: String, replying response: String,
                     afterSeconds delay: Int) throws {
        let body = stage.path("\(name)-response.http")
        try response.write(toFile: body, atomically: true, encoding: .utf8)
        let requestLog = stage.path("\(name)-request.log")
        let haltFile = stage.path("\(name)-halt")
        try self.init(stage, named: name, producing: """
        { trap 'exit 0' TERM INT
          n=0
          until [ $(wc -c < "\(requestLog)") -gt $before ] || [ -f "\(haltFile)" ] || [ $n -ge 600 ]; do sleep 0.1; n=$((n+1)); done
          sleep \(delay); cat "\(body)"; }
        """)
    }

    /// Accept one request and leave it unanswered for at most four seconds.
    ///
    /// The producer waits for the request before starting the bound, and polls
    /// the halt file throughout. A fixed sleep would outlive a test that failed
    /// before the client reached its own timeout and recreate the orphan this
    /// fixture's teardown exists to prevent.
    convenience init(_ stage: JourneyStage, named name: String, hangingForSeconds seconds: Int = 4)
        throws
    {
        let requestLog = stage.path("\(name)-request.log")
        let haltFile = stage.path("\(name)-halt")
        let ticks = max(1, min(seconds, 4) * 10)
        try self.init(stage, named: name, producing: """
        { trap 'exit 0' TERM INT
          n=0
          until [ $(wc -c < "\(requestLog)") -gt $before ] || [ -f "\(haltFile)" ] || [ $n -ge 50 ]; do sleep 0.1; n=$((n+1)); done
          n=0
          while [ ! -f "\(haltFile)" ] && [ $n -lt \(ticks) ]; do sleep 0.1; n=$((n+1)); done; }
        """)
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
        // THROWN, not returned quietly. A stub that never bound and said
        // nothing about it turns every journey built on it into a failure about
        // cowork — an empty request log reads exactly like a task that never
        // travelled, which is a claim two rows here are trying to make.
        guard isUp else { throw StubFault.neverBound(trouble) }
        // Bound, and nothing complained on the way. `reservedPort` closes its
        // socket before `nc` opens one, so another process on this machine can
        // take the port in between — and then `nc` fails with "Address already
        // in use" while SOMEBODY ELSE'S listener answers the readiness probe.
        // The journey would go on to measure a server it does not own.
        let complaint = (try? String(contentsOfFile: faults, encoding: .utf8)) ?? ""
        guard complaint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StubFault.boundBysomethingElse(port: port, said: complaint)
        }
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
        // FIRST, and before any signal. The producer is a pipeline child that
        // neither the shell's SIGKILL nor the pkill can reach, so the only way
        // to stop it is something it is already looking at — and it polls every
        // hundred milliseconds. Without this it stays alive as an orphan and
        // completes all six hundred of its sleeps; a full run left 69 of them.
        FileManager.default.createFile(atPath: halt, contents: nil)
        // SIGKILL rather than `terminate()`, and the shell BEFORE the `nc`.
        // A stub that relists cannot be allowed to run one more iteration of
        // its loop after `nc` has been killed — it would bind the port again on
        // the way out and leave a listener behind for whichever journey the
        // kernel next hands this number to. SIGTERM cannot do this job: a shell
        // waiting on a foreground pipeline defers it until the pipeline ends,
        // which is exactly the window the respawn happens in.
        if server.isRunning { kill(server.processIdentifier, SIGKILL) }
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

/// A kernel-chosen port whose reservation has been closed before it is handed
/// back. Used only where a journey needs a real connection refusal without
/// leaning on a fixed port another process may own.
func vacatedPort() throws -> Int { try reservedPort() }

enum StubFault: Error, CustomStringConvertible {
    case noPort
    case neverBound(String)
    case boundBysomethingElse(port: Int, said: String)

    var description: String {
        switch self {
        case .noPort:
            "no ephemeral port could be reserved for a stub endpoint"
        case let .neverBound(trouble):
            """
            a stub endpoint never bound its port, so no journey resting on it means \
            anything: \(trouble)
            """
        case let .boundBysomethingElse(port, said):
            """
            a stub endpoint complained while binding \(port), so the listener answering \
            on it is somebody else's: \(said.prefix(300))
            """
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
        kind = "openai_compatible"
        \(credential.map { "credential = \"\($0)\"" } ?? "")

        \(profiles)
        """)
    }

    /// A station naming SEVERAL providers at once.
    ///
    /// Two claims here need one station to hold two endpoints: that the station
    /// goes on serving after refusing an oversized response, and that a dialect
    /// this build does not relay is refused while the row beside it still works.
    /// Both are about ONE cowork process, so both need one configuration file
    /// that names both hosts.
    ///
    /// `kind` is REQUIRED on a provider row (ADR 008 clause 8), so a row that
    /// names none is given the OpenAI-compatible shape HERE, in the fixture,
    /// where somebody chose it — which is exactly what the loader stopped doing.
    /// An ordinary row is then byte for byte what `endpointConfigured` writes.
    func endpointConfigured(
        providers: [(name: String, port: Int, kind: String?)],
        credential: String? = nil
    ) throws -> [String: String] {
        let rows = providers.map { provider in
            """
            [provider.\(provider.name)]
            base_url = "http://127.0.0.1:\(provider.port)"
            kind = "\(provider.kind ?? "openai_compatible")"
            \(credential.map { "credential = \"\($0)\"" } ?? "")

            """
        }
        return try configured("""
        [cli.local]
        executable = "/bin/sh"
        args = ["-c", "printf 'a local worker ran'", "{task}"]
        task_delivery = "argv"

        \(rows.joined(separator: "\n"))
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
        { _ in .call(id: 2, "dispatch_start",
                     ["intent": "a journey dispatch", "task": task, "backend": backend, "workspace": NSNull()]) },
        { replies in
            refused = replies[2]?.isError ?? false
            return .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                         "timeout_seconds": waitingSeconds])
        },
    ], environment: environment)
    return (id: identifier(replies[2]), status: replies[3]?.text ?? "",
            dispatchWasRefused: refused)
}

/// Two dispatches, one after the other, inside ONE cowork process.
///
/// "The station goes on serving" is a claim about a resident server surviving
/// something, and it cannot be made across two sessions. `converse` starts a
/// fresh cowork for every conversation it is given, so two calls to
/// `endpointEnding` measure two processes: whatever an oversized response left
/// behind — a wedged accounting, a held allocation, a capture that never
/// released — died with the first one, and the second would succeed on a build
/// that leaks every time.
func twoEndpointEndings(
    _ first: (task: String, backend: String),
    then second: (task: String, backend: String),
    in environment: [String: String],
    waitingSeconds: Int = 60
) throws -> (first: (id: String, status: String), second: (id: String, status: String)) {
    let replies = try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch_start", ["intent": "a journey dispatch", "task": first.task, "backend": first.backend,
                                         "workspace": NSNull()]) },
        { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                           "timeout_seconds": waitingSeconds]) },
        { _ in .call(id: 4, "dispatch_start", ["intent": "a journey dispatch", "task": second.task, "backend": second.backend,
                                         "workspace": NSNull()]) },
        { replies in .call(id: 5, "dispatch_wait", ["id": identifier(replies[4]),
                                           "timeout_seconds": waitingSeconds]) },
    ], environment: environment)
    return (first: (id: identifier(replies[2]), status: replies[3]?.text ?? ""),
            second: (id: identifier(replies[4]), status: replies[5]?.text ?? ""))
}

// MARK: Reading a request off the wire

/// The one request line, headers and body a stub recorded, as a journey asks
/// questions of it.
///
/// A raw `contains` over the whole log cannot tell a header from a body or one
/// request from two, and every claim the design makes about the REQUEST is
/// exactly that kind of distinction: the model name must be in the body and
/// must NOT be `provider/model`; `Authorization` must be absent rather than
/// empty; there must be one request and not two.
struct SentRequest {
    /// Every byte the stub recorded, whole.
    let raw: String
    /// `POST /v1/chat/completions HTTP/1.1`, or empty if nothing arrived.
    let requestLine: String
    /// Header names lowercased, values as sent. A repeated header keeps the
    /// last, which is enough for everything asked here.
    let headers: [String: String]
    /// Everything after the blank line.
    let body: String
    /// How many request lines the log holds. More than one is a retry.
    let count: Int

    init(_ received: String) {
        raw = received
        let normalised = received.replacingOccurrences(of: "\r\n", with: "\n")
        count = normalised.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { $0.hasSuffix(" HTTP/1.1") || $0.hasSuffix(" HTTP/1.0") }.count
        let halves = normalised.components(separatedBy: "\n\n")
        let head = halves.first ?? ""
        body = halves.count > 1 ? halves.dropFirst().joined(separator: "\n\n") : ""
        var lines = head.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        requestLine = lines.first ?? ""
        lines = Array(lines.dropFirst())
        var read: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon].lowercased()
            read[name] = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
        }
        headers = read
    }

    /// The value of one header, by a name matched case-insensitively — HTTP
    /// field names are case-insensitive and a journey that only looked for
    /// `Authorization` would miss `authorization`.
    subscript(_ name: String) -> String? { headers[name.lowercased()] }

    /// The request's JSON body, decoded. `nil` when it was not JSON at all,
    /// which is itself something a journey may assert on.
    var json: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any]
    }

    /// A short, quotable rendering for a failure message.
    var summary: String { String(raw.prefix(600)) }
}

extension StubEndpoint {
    /// What reached this endpoint, read as a request rather than as a string.
    var request: SentRequest { SentRequest(received) }
}

import CoworkKit
import CoworkWire
import Darwin
import Foundation

/// THE THING A CLIENT ACTUALLY LAUNCHES.
///
/// `~/.claude.json` starts `~/.cowork/bin/cowork` with no arguments and holds
/// its stdio, and after this change that invocation is this: a shim that finds
/// the one cowork on this machine, starts it if nobody has, says which session
/// it is, and then does nothing but carry bytes. Nobody edits a client
/// configuration, and nobody has to know a daemon exists.
///
/// It is deliberately almost empty. Everything that decides anything lives in
/// the daemon, so a fix installed once is a fix every session gets — which was
/// the entire complaint: seven servers, seven frozen snapshots, and a fix at
/// 15:57 reaching none of them.
func connectOneSessionThroughTheDaemon() async -> Never {
    let own = SessionIdentity.own()
    let paths = Ground.paths(in: own.environment)
    let socket = DaemonSocket(besidesConfigurationAt: paths.configuration)
    let executable = BuildFingerprint.ownExecutable()
    let fingerprint = BuildFingerprint.of(executable)

    let hello = ConnectionHello(
        processID: own.processID, workingDirectory: own.workingDirectory,
        environment: own.environment, recordsPath: paths.records,
        configurationPath: paths.configuration, fingerprint: fingerprint,
        executablePath: executable.path)

    // A drain can take as long as the longest worker, and waiting is the design
    // rather than a timeout to tune: the alternative is killing somebody's work
    // because a new binary arrived. This is a long time in wall clock and a
    // bounded one in code, so a wedged daemon eventually says so instead of
    // holding a session forever.
    let attemptCeiling = 4 * 60 * 60 * 4      // four hours at 250 ms
    var attempts = 0
    var starting: Process?
    while attempts < attemptCeiling {
        attempts += 1
        guard let connection = socket.connect() else {
            // Nobody serving. Start one and come back — losing the race to
            // another session is fine, because the loser exits and both of us
            // then find the winner.
            // Started ONCE per absence, not once per tick. A shim that spawned
            // a cowork every 250 ms while a daemon was still binding its socket
            // would put a burst of losing processes on the machine for no
            // reason — every one of them takes the lock, loses, and exits.
            // **A COWORK THAT CANNOT START IS SAID, NOT WAITED FOR.** A
            // configuration it refuses, a records root that is not its to
            // serve — every one of those is permanent, and a shim that went on
            // asking would hold a session for hours over a fault whose whole
            // explanation had already been written to a log nobody knows about.
            // The daemon's own exit status is this session's.
            if let daemon = starting, !daemon.isRunning, daemon.terminationStatus != 0 {
                let logPath = socket.directory.appendingPathComponent("cowork.log").path
                let status = daemon.terminationStatus
                let said = "cowork: the cowork that serves this machine could not "
                    + "start (exit \(status)). Its reason is in \(logPath), or run "
                    + "`cowork serve` to see it.\n"
                FileHandle.standardError.write(Data(said.utf8))
                exit(daemon.terminationStatus)
            }
            // Started ONCE per absence, not once per tick. A shim that spawned
            // a cowork every 250 ms while a daemon was still binding its socket
            // would put a burst of losing processes on the machine for no
            // reason — every one of them takes the lock, loses, and exits.
            if starting == nil {
                starting = startADaemon(socketDirectory: socket.directory)
            }
            try? await Task.sleep(for: .milliseconds(250))
            continue
        }
        guard let framed = try? hello.framed(),
              writeWhole(framed, to: connection) else {
            close(connection)
            try? await Task.sleep(for: .milliseconds(250))
            continue
        }
        switch readGreeting(from: connection) {
        case let .serving(notes):
            starting = nil
            for note in notes { FileHandle.standardError.write(Data("\(note)\n".utf8)) }
            await carryBytes(between: connection)
        case let .retiring(reason):
            // The daemon in front of us is the OLD build. It has stopped taking
            // sessions and will go when its last worker finishes; the binary
            // that will serve this session is this one. Said out loud, because
            // a session that appears to hang while a stranger's worker finishes
            // is otherwise a mystery.
            FileHandle.standardError.write(Data("cowork: \(reason)\n".utf8))
            close(connection)
            try? await Task.sleep(for: .milliseconds(250))
        case let .refused(message, status):
            FileHandle.standardError.write(Data("\(message)\n".utf8))
            close(connection)
            exit(status)
        case nil:
            close(connection)
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
    FileHandle.standardError.write(Data(
        "cowork: no cowork became available to serve this session\n".utf8))
    exit(69)   // EX_UNAVAILABLE
}

/// Start the one cowork, detached from this session.
///
/// A new session, so it outlives the client that happened to be first: the
/// daemon serves every session on the machine and must not die with whichever
/// one started it. Its stdio is closed rather than inherited — a daemon writing
/// into one session's pipe would be writing into a protocol.
@discardableResult
private func startADaemon(socketDirectory: URL) -> Process? {
    let executable = BuildFingerprint.ownExecutable()
    let daemon = Process()
    daemon.executableURL = executable
    daemon.arguments = ["serve"]
    daemon.standardInput = FileHandle.nullDevice
    daemon.standardOutput = FileHandle.nullDevice
    // ITS COMPLAINTS GO TO A FILE, NEVER TO THIS SESSION'S STDERR. A daemon
    // holding one client's pipe holds it for the daemon's whole life, so that
    // client never sees the end of its own error stream — and every later
    // session's complaints would arrive in the terminal of whoever happened to
    // start the daemon first.
    // The run directory may not exist yet — the daemon makes it — so its log is
    // opened best-effort here and the daemon's own exit status is what a session
    // is told when there is nothing to open.
    try? FileManager.default.createDirectory(at: socketDirectory,
                                             withIntermediateDirectories: true,
                                             attributes: [.posixPermissions: 0o700])
    let log = socketDirectory.appendingPathComponent("cowork.log")
    if !FileManager.default.fileExists(atPath: log.path) {
        FileManager.default.createFile(atPath: log.path, contents: nil,
                                       attributes: [.posixPermissions: 0o600])
    }
    daemon.standardError = (try? FileHandle(forWritingTo: log)).map { handle -> FileHandle in
        handle.seekToEndOfFile()
        return handle
    } ?? FileHandle.nullDevice
    daemon.currentDirectoryURL = URL(fileURLWithPath: "/")
    do {
        try daemon.run()
    } catch {
        return nil
    }
    return daemon
}

/// STDIN TO THE DAEMON, THE DAEMON TO STDOUT, and the honest ending.
///
/// The forwarding reads FRAMES rather than bytes in one direction, and that is
/// not tidiness: when a daemon dies under a session, every request that session
/// is waiting on must be answered, by name, or the client waits forever for a
/// reply nobody is going to send. Answering needs the request's own id, and an
/// id is only knowable to something that parses the line.
private func carryBytes(between connection: Int32) async -> Never {
    let outstanding = OutstandingRequests()

    // The daemon's answers, forwarded EXACTLY and noticed on the way past.
    //
    // The bytes a client reads are the bytes the daemon sent, unchanged. The
    // frames are read as well as forwarded for one reason: an answer is what
    // takes a request off the outstanding list, and a shim that only watched
    // requests would answer an already-answered id when the daemon went away —
    // two responses under one id, which is worse than the silence it was
    // fixing.
    let downstream = Thread {
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let read = buffer.withUnsafeMutableBytes {
                Darwin.read(connection, $0.baseAddress, $0.count)
            }
            if read <= 0 {
                if read < 0, errno == EINTR { continue }
                break
            }
            _ = buffer.withUnsafeBytes {
                writeWhole(Data($0[..<read]), to: STDOUT_FILENO)
            }
            pending.append(contentsOf: buffer[..<read])
            while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                outstanding.answered(Data(pending[..<newline]))
                pending = pending[(newline + 1)...]
            }
        }
        // THE DAEMON IS GONE. Every request this session is still waiting on is
        // answered by name rather than left hanging, and the session is told
        // what happened rather than watching cowork disappear.
        for id in outstanding.take() {
            let refusal = #"{"jsonrpc":"2.0","id":\#(id),"error":{"code":-32001,"message":"#
                + #""the cowork serving this session went away; its workers went with it, and "#
                + #"their records say so"}}"# + "\n"
            _ = writeWhole(Data(refusal.utf8), to: STDOUT_FILENO)
        }
        exit(0)
    }
    downstream.start()

    // The session's requests, frame by frame, so an id is known before it is
    // sent and forgotten when it is answered.
    var pending = Data()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
        let read = buffer.withUnsafeMutableBytes {
            Darwin.read(STDIN_FILENO, $0.baseAddress, $0.count)
        }
        if read <= 0 {
            if read < 0, errno == EINTR { continue }
            break
        }
        pending.append(contentsOf: buffer[..<read])
        while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let line = Data(pending[..<newline])
            pending = pending[(newline + 1)...]
            outstanding.noticing(line)
            var framed = line
            framed.append(UInt8(ascii: "\n"))
            guard writeWhole(framed, to: connection) else { break }
        }
    }
    // The client hung up. Half-closing the connection is what tells the daemon
    // this session is over, which is what ends its workers — and the daemon's
    // last words, if any, still arrive on the read side.
    _ = Darwin.shutdown(connection, SHUT_WR)
    // THEN THE SHIM ENDS, on a bound. It used to sleep here for ever, trusting
    // the daemon to close its side and let the downstream reader exit — and
    // the daemon never does, so every session that ever connected left a shim
    // behind. Measured 2026-09-03 on the first live run: a client closed its
    // stdin and the shim was still alive fifteen seconds later, with nobody to
    // talk to and nobody to talk for. The bound is what a graceful ending is
    // allowed to cost; past it, nothing the daemon could still say has a reader.
    try? await Task.sleep(for: .seconds(2))
    exit(0)
}

/// The requests a session is waiting on, so a daemon that dies can be reported
/// as one answer per request rather than as silence.
private final class OutstandingRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: [String] = []

    /// One line, looked at for exactly two things: does it carry an id, and is
    /// it a request or an answer. Nothing else about it is cowork's business —
    /// the shim forwards what it was given.
    func noticing(_ line: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["method"] != nil, let id = object["id"]
        else { return }
        guard let rendered = Self.spelling(of: id) else { return }
        lock.lock()
        ids.append(rendered)
        lock.unlock()
    }

    /// One line the daemon sent. An answer carries an id and no method, and it
    /// is what closes that request.
    func answered(_ line: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["method"] == nil, let id = object["id"], let rendered = Self.spelling(of: id)
        else { return }
        lock.lock()
        if let index = ids.firstIndex(of: rendered) { ids.remove(at: index) }
        lock.unlock()
    }

    private static func spelling(of id: Any) -> String? {
        switch id {
        case let number as Int: "\(number)"
        case let text as String: "\"\(text)\""
        default: nil
        }
    }

    func take() -> [String] {
        lock.lock()
        defer { ids = []; lock.unlock() }
        return ids
    }
}

/// The daemon's one line of answer before the protocol starts.
private func readGreeting(from descriptor: Int32) -> DaemonGreeting? {
    var pending = Data()
    var byte: UInt8 = 0
    while pending.count < 1 << 20 {
        let read = Darwin.read(descriptor, &byte, 1)
        if read == 0 { return nil }
        if read < 0 {
            if errno == EINTR { continue }
            return nil
        }
        if byte == UInt8(ascii: "\n") {
            return try? JSONDecoder().decode(DaemonGreeting.self, from: pending)
        }
        pending.append(byte)
    }
    return nil
}

/// Every byte or nothing — the same rule the daemon's own transport keeps, for
/// the same reason.
@discardableResult
private func writeWhole(_ data: Data, to descriptor: Int32) -> Bool {
    var remaining = data
    while !remaining.isEmpty {
        let written = remaining.withUnsafeBytes {
            Darwin.write(descriptor, $0.baseAddress, $0.count)
        }
        if written > 0 {
            remaining = remaining.dropFirst(written)
            continue
        }
        if written < 0, errno == EINTR { continue }
        if written < 0, errno == EAGAIN || errno == EWOULDBLOCK {
            var waiting = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
            _ = poll(&waiting, 1, 50)
            continue
        }
        return false
    }
    return true
}

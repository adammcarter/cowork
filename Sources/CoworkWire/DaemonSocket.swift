import CryptoKit
import Darwin
import Foundation

/// WHO IS ON THE OTHER END, said once, as the first line of a connection.
///
/// The daemon has no way to observe any of this for itself, and that is the
/// whole point: its own pid, cwd and environment are the daemon's, and a record
/// stamped from them would say every dispatch on the machine came from one
/// place. So the shim — which IS the session, holding its stdio and standing in
/// its process tree — states it, and the daemon stamps records with what it was
/// told.
///
/// **The environment travels whole.** It decides the lineage that separates one
/// session's dispatches from another's, the tmux pane and agent session a panel
/// filters by, the `env:NAME` credentials a backend resolves, and the
/// environment a worker is launched into. Sending a chosen subset would mean
/// deciding, here, which of a user's own variables their own worker is allowed
/// to see — and getting that list wrong is silent. The socket is 0600 in an
/// owner-only directory and both ends are the same person, so what crosses it is
/// what that person's shell already held.
public struct ConnectionHello: Codable, Sendable, Equatable {
    /// The shim's process id. Its parents are what name the launcher and the
    /// terminal on every record this connection makes.
    public let processID: Int32
    public let workingDirectory: String
    public let environment: [String: String]
    /// Where this session expects its records and its configuration. A daemon
    /// serving a different root refuses BY NAME rather than quietly filing the
    /// session's work somewhere it will never look for it.
    public let recordsPath: String
    public let configurationPath: String
    /// WHICH BUILD the shim is. A daemon whose own fingerprint differs is
    /// serving code the user has since replaced, and is asked to retire.
    public let fingerprint: String
    /// Where the connecting build lives, resolved. It is how a daemon tells a
    /// NEW INSTALL — a different build at the daemon's own path, which retires
    /// it — from a STRAY build somewhere else, which must not: a debug build
    /// run from a worktree against the machine's configuration retired the
    /// installed daemon under three hour-long workers on 2026-09-03, and every
    /// other session on the machine waited behind them. Optional on the wire
    /// so a hello written before this existed still decodes; absent reads as
    /// "not the install".
    public let executablePath: String?

    public init(processID: Int32, workingDirectory: String, environment: [String: String],
                recordsPath: String, configurationPath: String, fingerprint: String,
                executablePath: String? = nil) {
        self.processID = processID
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.recordsPath = recordsPath
        self.configurationPath = configurationPath
        self.fingerprint = fingerprint
        self.executablePath = executablePath
    }

    /// One line, newline-terminated, exactly as the protocol frames everything
    /// else on this wire.
    public func framed() throws -> Data {
        var data = try JSONEncoder().encode(self)
        data.append(UInt8(ascii: "\n"))
        return data
    }

    public static func read(from descriptor: Int32) throws -> ConnectionHello {
        var pending = Data()
        var byte: UInt8 = 0
        while pending.count < 4 * 1024 * 1024 {
            let read = Darwin.read(descriptor, &byte, 1)
            if read == 0 { throw Refused.hungUpBeforeSayingWhoItWas }
            if read < 0 {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK {
                    var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                    _ = poll(&waiting, 1, 100)
                    continue
                }
                throw Refused.hungUpBeforeSayingWhoItWas
            }
            if byte == UInt8(ascii: "\n") {
                return try JSONDecoder().decode(ConnectionHello.self, from: pending)
            }
            pending.append(byte)
        }
        throw Refused.saidTooMuchBeforeItsFirstNewline
    }

    public enum Refused: Error, Equatable, CustomStringConvertible {
        case hungUpBeforeSayingWhoItWas
        case saidTooMuchBeforeItsFirstNewline

        public var description: String {
            switch self {
            case .hungUpBeforeSayingWhoItWas:
                "a session connected and left before saying which session it was"
            case .saidTooMuchBeforeItsFirstNewline:
                "a session's opening line never ended"
            }
        }
    }
}

/// WHICH BUILD THIS IS, in the only terms that cannot be wrong.
///
/// The digest of the executable's own bytes, and deliberately NOT the release
/// version string: every development build of a release carries the same
/// version, so a version comparison would let a freshly installed binary attach
/// to a daemon running the code it just replaced — which is exactly the failure
/// this whole change exists to end.
public enum BuildFingerprint {
    public static func of(_ executable: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: executable) else { return "unknown" }
        defer { try? handle.close() }
        var digest = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            digest.update(data: chunk)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// This process's own.
    public static func own() -> String {
        of(ownExecutable())
    }

    /// WHERE THIS PROCESS'S BINARY IS, from the kernel rather than from
    /// `argv[0]`. A daemon that has `chdir("/")` cannot resolve a relative
    /// `argv[0]` any more, and a fingerprint of a path that no longer resolves
    /// is "unknown" — which matched no hello, and retired the daemon on the
    /// first session to attach.
    public static func ownExecutable() -> URL {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else {
            return URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath()
    }
}

/// THE ONE SOCKET, and the lock that makes "one" true.
///
/// A socket file is not a lock: an abandoned one from a daemon that crashed
/// looks exactly like a live one, and two shims starting at the same moment both
/// find nothing there. So the lock is a separate file held with `flock` for the
/// daemon's whole life, and the socket is only ever bound by whoever holds it.
///
/// ```
///   <config dir>/run/cowork.lock   flock, held for the daemon's life
///   <config dir>/run/cowork.sock   0600, replaced when the lock proves stale
/// ```
///
/// **Beside the configuration**, because that is what a cowork is: one daemon
/// per configuration file, and a session pointing `COWORK_CONFIG` somewhere else
/// gets a daemon of its own for free. That is what keeps a test's daemon off the
/// owner's socket without anybody remembering to arrange it.
public struct DaemonSocket: Sendable {
    public let directory: URL
    public var socketPath: URL { directory.appendingPathComponent("cowork.sock") }
    public var lockPath: URL { directory.appendingPathComponent("cowork.lock") }

    /// A unix socket address is 104 bytes and no more, which is short enough
    /// that a real path can miss it: a records root under a temporary directory
    /// spends most of the budget before cowork adds anything. So the natural
    /// place is beside the configuration, and when that will not fit the socket
    /// moves to a short directory named by a DIGEST of the same configuration
    /// path — which keeps the property that made "beside the configuration"
    /// worth having: one daemon per configuration, and a session pointing
    /// `COWORK_CONFIG` elsewhere gets a daemon of its own without anybody
    /// arranging it.
    public init(besidesConfigurationAt configurationPath: String) {
        let beside = URL(fileURLWithPath: configurationPath)
            .deletingLastPathComponent()
            .appendingPathComponent("run", isDirectory: true)
        if beside.appendingPathComponent("cowork.sock").path.utf8.count <= Self.addressCeiling {
            directory = beside
            return
        }
        let digest = SHA256.hash(data: Data(configurationPath.utf8))
            .map { String(format: "%02x", $0) }.joined().prefix(16)
        directory = URL(fileURLWithPath: "/tmp/cowork-\(digest)", isDirectory: true)
    }

    /// `sun_path` is 104 bytes on Darwin, and one of them is the terminator.
    static let addressCeiling = MemoryLayout<sockaddr_un>.size
        - MemoryLayout<UInt8>.size * 2 - 1

    public init(directory: URL) { self.directory = directory }

    public enum Refused: Error, CustomStringConvertible {
        case directoryNotOurs(String, mode: mode_t)
        case couldNotMakeDirectory(String, String)
        case pathTooLongForASocket(String)
        case alreadyServed
        case couldNotBind(String)

        public var description: String {
            switch self {
            case let .directoryNotOurs(path, mode):
                "\(path) is not cowork's to serve from: it is mode "
                    + String(format: "%o", mode & 0o777)
                    + " and cowork's own run directory must be reachable by nobody else"
            case let .couldNotMakeDirectory(path, reason):
                "cowork could not make \(path): \(reason)"
            case let .pathTooLongForASocket(path):
                "\(path) is too long to be a unix socket address"
            case .alreadyServed:
                "another cowork already holds this socket"
            case let .couldNotBind(reason):
                "cowork could not take its socket: \(reason)"
            }
        }
    }

    /// The run directory, owner-only, made if it is not there and REFUSED BY
    /// NAME if it is there and open to anybody else. Everything that crosses
    /// this socket is one user's environment and one user's work.
    public func establishDirectory() throws {
        var status = stat()
        if stat(directory.path, &status) == 0 {
            guard status.st_mode & 0o077 == 0 else {
                throw Refused.directoryNotOurs(directory.path, mode: status.st_mode)
            }
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw Refused.couldNotMakeDirectory(directory.path, "\(error)")
        }
    }

    /// Take the lock, or say somebody else already has it.
    ///
    /// The descriptor is RETURNED and must be held for as long as the daemon
    /// serves: closing it releases the lock, and a lock nobody holds is two
    /// daemons on one records root.
    public func takeLock() throws -> Int32 {
        try establishDirectory()
        let descriptor = open(lockPath.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw Refused.couldNotBind("\(lockPath.path): \(String(cString: strerror(errno)))")
        }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            throw Refused.alreadyServed
        }
        return descriptor
    }

    /// Bind and listen. Call this ONLY while holding the lock.
    ///
    /// A socket file left by a daemon that died is unlinked here rather than
    /// refused: holding the lock is proof nobody is serving through it, so the
    /// file is litter and litter must not lock a user out of their own machine
    /// forever. Without the lock this would be a guess, and the guess would
    /// sometimes unlink a live daemon's socket.
    public func bind() throws -> Int32 {
        unlink(socketPath.path)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else {
            throw Refused.couldNotBind(String(cString: strerror(errno)))
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socketPath.path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path) - 1
        guard path.count <= capacity else {
            close(listener)
            throw Refused.pathTooLongForASocket(socketPath.path)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            destination.copyBytes(from: path)
        }
        // The socket is created 0600 rather than chmod'd afterwards: a window in
        // which it is world-reachable is a window, however short.
        let previousMask = umask(0o177)
        defer { umask(previousMask) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(listener, 64) == 0 else {
            let reason = String(cString: strerror(errno))
            close(listener)
            throw Refused.couldNotBind(reason)
        }
        return listener
    }

    /// Open a connection to whoever is serving, or say nobody is.
    public func connect() -> Int32? {
        let end = socket(AF_UNIX, SOCK_STREAM, 0)
        guard end >= 0 else { return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socketPath.path.utf8)
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path) - 1 else {
            close(end)
            return nil
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        let joined = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(end, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard joined == 0 else {
            close(end)
            return nil
        }
        return end
    }
}

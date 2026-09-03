//: @use-case:infra.daemon.exactly_one_cowork_holds_the_socket
import Darwin
import Foundation
import Testing

@testable import CoworkWire

/// The socket is held by ONE cowork, and "one" is a lock rather than a hope.
///
/// A socket file is not evidence. One left behind by a daemon that crashed looks
/// exactly like one a live daemon is serving through, and two sessions starting
/// at the same moment both look and both find nothing. Every case below is a way
/// that guess goes wrong.
@Suite struct ExactlyOneCoworkHoldsTheSocketTests {
    /// A stale socket file — the daemon that made it is gone — is REPLACED, not
    /// refused. Otherwise one crash locks a user out of their own machine until
    /// they know to delete a file nobody told them about.
    @Test func aSocketFileLeftByADeadCoworkIsReplaced() throws {
        let stage = try Stage()
        let socket = DaemonSocket(directory: stage.directory.appendingPathComponent("run"))
        try socket.establishDirectory()
        // Exactly what a dead daemon leaves: the file, and nobody serving.
        FileManager.default.createFile(atPath: socket.socketPath.path, contents: Data())

        let lock = try socket.takeLock()
        let listener = try socket.bind()
        defer { close(listener); close(lock) }
        #expect(socket.connect() != nil, "a fresh cowork could not take a socket a dead one left")
    }

    /// Two coworks racing to serve end as one daemon and one refusal — the
    /// refusal being the thing that sends the loser to connect instead.
    @Test func twoCoworksRacingLeaveExactlyOneServing() throws {
        let stage = try Stage()
        let socket = DaemonSocket(directory: stage.directory.appendingPathComponent("run"))
        let first = try socket.takeLock()
        defer { close(first) }
        let listener = try socket.bind()
        defer { close(listener) }

        #expect(throws: DaemonSocket.Refused.self) { _ = try socket.takeLock() }
    }

    /// And the lock is a LIFETIME, not a moment: released only when the daemon
    /// that held it is gone.
    @Test func theLockIsFreeAgainOnceTheDaemonLetsGo() throws {
        let stage = try Stage()
        let socket = DaemonSocket(directory: stage.directory.appendingPathComponent("run"))
        let held = try socket.takeLock()
        close(held)
        let taken = try socket.takeLock()
        close(taken)
    }

    /// A run directory anybody else can reach is refused BY NAME. Everything
    /// that crosses this socket is one user's whole environment.
    @Test func aRunDirectoryOpenToAnybodyElseIsRefusedByName() throws {
        let stage = try Stage()
        let socket = DaemonSocket(directory: stage.directory.appendingPathComponent("run"))
        try socket.establishDirectory()
        chmod(socket.directory.path, 0o755)
        #expect(throws: DaemonSocket.Refused.self) { try socket.establishDirectory() }
    }

    /// The socket cowork makes is reachable by nobody but its owner.
    @Test func theSocketIsOwnerOnly() throws {
        let stage = try Stage()
        let socket = DaemonSocket(directory: stage.directory.appendingPathComponent("run"))
        let lock = try socket.takeLock()
        let listener = try socket.bind()
        defer { close(listener); close(lock) }
        var status = stat()
        #expect(stat(socket.socketPath.path, &status) == 0)
        #expect(status.st_mode & 0o777 == 0o600)
    }

    /// One daemon per CONFIGURATION, which is what keeps a test's daemon off
    /// the owner's socket without anybody having to remember to arrange it.
    @Test func theSocketLivesBesideTheConfigurationItServes() {
        let socket = DaemonSocket(besidesConfigurationAt: "/somewhere/.cowork/config.toml")
        #expect(socket.socketPath.path == "/somewhere/.cowork/run/cowork.sock")
    }

    /// A unix socket address is 104 bytes, and a configuration under a
    /// temporary directory can spend that on its own. The socket moves rather
    /// than the daemon failing to serve — and two configurations still get two
    /// sockets, because the short name is a digest of the path it stands for.
    @Test func aConfigurationTooDeepToHoldASocketStillGetsOneOfItsOwn() {
        let deep = "/var/folders/1w/" + String(repeating: "a", count: 90) + "/.cowork/config.toml"
        let socket = DaemonSocket(besidesConfigurationAt: deep)
        #expect(socket.socketPath.path.utf8.count <= DaemonSocket.addressCeiling)
        let other = DaemonSocket(besidesConfigurationAt: deep + "2")
        #expect(socket.socketPath != other.socketPath,
                "two configurations were given one socket, so two roots would share a daemon")
    }
}

/// A session says who it is as the first line of its connection, and the daemon
/// stamps records with that rather than with its own facts.
@Suite struct ASessionSaysWhichSessionItIsTests {
    @Test func aHelloSurvivesTheWireExactly() throws {
        let hello = ConnectionHello(
            processID: 4242, workingDirectory: "/repo/project",
            environment: ["COWORK_ROOT_ID": "s_ONE", "TMUX_PANE": "%7"],
            recordsPath: "/records", configurationPath: "/config.toml",
            fingerprint: "abc123")
        var ends: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        defer { close(ends[0]); close(ends[1]) }
        let framed = try hello.framed()
        _ = framed.withUnsafeBytes { Darwin.write(ends[0], $0.baseAddress, $0.count) }
        #expect(try ConnectionHello.read(from: ends[1]) == hello)
    }

    /// A session that connects and leaves without saying who it is is refused by
    /// name rather than served as somebody.
    @Test func aSessionThatSaysNothingIsRefusedByName() throws {
        var ends: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        defer { close(ends[1]) }
        close(ends[0])
        #expect(throws: ConnectionHello.Refused.hungUpBeforeSayingWhoItWas) {
            _ = try ConnectionHello.read(from: ends[1])
        }
    }

    /// The fingerprint is the executable's own bytes. Two different builds
    /// cannot share one, which a release version string cannot promise.
    @Test func twoDifferentBuildsHaveDifferentFingerprints() throws {
        let stage = try Stage()
        let one = stage.directory.appendingPathComponent("one")
        let other = stage.directory.appendingPathComponent("other")
        try Data("a build".utf8).write(to: one)
        try Data("a different build".utf8).write(to: other)
        #expect(BuildFingerprint.of(one) != BuildFingerprint.of(other))
        #expect(BuildFingerprint.of(one) == BuildFingerprint.of(one))
    }
}

/// A temporary directory, gone when the test is.
final class Stage {
    let directory: URL

    init() throws {
        // SHORT on purpose: a unix socket address is 104 bytes, and a path under
        // the system temporary directory spends most of that before cowork adds
        // a name to it. Named by THIS PROCESS and a counter rather than by a
        // truncated UUID: eight hex characters collided with a directory an
        // earlier run had left behind, and the test failed on a permission
        // rather than on anything it was asking about.
        directory = URL(fileURLWithPath: "/tmp/cw-\(getpid())-\(Stage.next())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    private static let counter = NSLock()
    nonisolated(unsafe) private static var made = 0
    private static func next() -> Int {
        counter.lock()
        defer { made += 1; counter.unlock() }
        return made
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}
//: @use-case:end infra.daemon.exactly_one_cowork_holds_the_socket

//: @use-case:infra.daemon.one_message_is_written_at_a_time
import Darwin
import Foundation
import Testing

@testable import CoworkWire

/// One connection's writes are ATOMIC with respect to each other, and this is
/// the test that says so.
///
/// Measured 2026-09-02 against the SDK's own stdio transport: `send` handles a
/// short write by sleeping INSIDE the actor, which is a suspension point — so a
/// second `send` entering during that sleep writes its own bytes into the middle
/// of the first message. A notification sent while a reply over the pipe buffer
/// was half written arrived spliced, and the client reported a parse error at
/// column 65538. A pipe buffer is 64 KiB, which is why the failure needed a
/// large reply to appear at all and why it never showed up in a unit test.
///
/// The daemon makes this worse rather than better: every connection now carries
/// cowork's own diagnostics beside its replies, and a big `dispatch_output` page
/// is exactly the reply a log line lands in the middle of. So the transport
/// serialises writes itself rather than trusting actor isolation to do it.
@Suite struct TwoMessagesNeverSpliceIntoEachOtherTests {
    /// A reply far larger than any socket buffer, and a notification sent while
    /// it is still going out. Both must arrive WHOLE, each on its own line.
    @Test func aLargeReplyAndANotificationBothArriveIntact() async throws {
        let pair = try SocketPair()
        let transport = SocketTransport(descriptor: pair.near)
        try await transport.connect()

        // 512 KiB — eight pipe buffers, so a short write is certain rather than
        // lucky. One repeated character, so a splice shows up as a wrong byte
        // rather than as something a reader has to reason about.
        let large = Data(String(repeating: "R", count: 512 * 1024).utf8)
        let small = Data(#"{"method":"notifications/message"}"#.utf8)

        let reader = Task { try Frames.read(2, from: pair.far) }
        async let big: Void = transport.send(large)
        async let little: Void = transport.send(small)
        _ = try await (big, little)

        let frames = try await reader.value
        #expect(Set(frames) == Set([large, small]),
                "two messages on one connection arrived as something other than themselves — a write interleaved with another write")
    }

    /// The same claim under pressure: many messages, sent from many tasks at
    /// once. Every one arrives whole, and none arrives twice.
    @Test func manyConcurrentSendsAllArriveWhole() async throws {
        let pair = try SocketPair()
        let transport = SocketTransport(descriptor: pair.near)
        try await transport.connect()

        let messages = (0..<40).map { index in
            Data(String(repeating: "\(index % 10)", count: 70 * 1024).utf8)
                + Data("|\(index)".utf8)
        }
        let reader = Task { try Frames.read(messages.count, from: pair.far) }
        await withThrowingTaskGroup(of: Void.self) { group in
            for message in messages {
                group.addTask { try await transport.send(message) }
            }
            while let _ = try? await group.next() {}
        }
        let frames = try await reader.value
        #expect(Set(frames) == Set(messages))
    }

    /// ONE SESSION THAT STOPPED READING DOES NOT STOP THE OTHERS.
    ///
    /// The daemon serves every session on the machine, so a client that wedges
    /// with a full socket buffer must cost that client and nobody else. It is
    /// the reason the wait for room happens on this connection's own queue
    /// rather than on the threads every session's work shares: a handful of
    /// blocked connections would otherwise be the whole cooperative pool.
    @Test func aSessionThatStoppedReadingDoesNotHoldUpAnother() async throws {
        let wedged = try SocketPair()
        let healthy = try SocketPair()
        let stuck = SocketTransport(descriptor: wedged.near)
        let fine = SocketTransport(descriptor: healthy.near)
        try await stuck.connect()
        try await fine.connect()

        // Nobody ever reads `wedged.far`, so this fills the buffer and stays
        // unfinished for the whole test.
        let held = Task { try await stuck.send(Data(String(repeating: "W", count: 4 << 20).utf8)) }
        let reader = Task { try Frames.read(1, from: healthy.far) }
        let passing = Data(String(repeating: "H", count: 256 * 1024).utf8)
        try await fine.send(passing)
        #expect(try await reader.value == [passing],
                "a session that stopped reading held up a session that had not")
        held.cancel()
    }

    /// A message goes out whole even when the reader takes its time — the case
    /// that produces the short write in the first place.
    @Test func aSlowReaderStillReceivesAWholeMessage() async throws {
        let pair = try SocketPair()
        let transport = SocketTransport(descriptor: pair.near)
        try await transport.connect()
        let large = Data(String(repeating: "S", count: 400 * 1024).utf8)
        let reader = Task {
            try await Task.sleep(for: .milliseconds(120))
            return try Frames.read(1, from: pair.far)
        }
        try await transport.send(large)
        #expect(try await reader.value == [large])
    }
}

/// Two ends of one connected socket, closed when the test is done with them.
struct SocketPair: ~Copyable {
    let near: Int32
    let far: Int32

    init() throws {
        var ends: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else {
            throw Failure(message: "socketpair: \(String(cString: strerror(errno)))")
        }
        near = ends[0]
        far = ends[1]
    }

    deinit {
        close(near)
        close(far)
    }

    struct Failure: Error { let message: String }
}

/// The far end of a connection, read as the newline-delimited frames the
/// protocol carries. Blocking on purpose: the point of the test is what actually
/// reached the wire.
enum Frames {
    static func read(_ count: Int, from descriptor: Int32) throws -> [Data] {
        var pending = Data()
        var frames: [Data] = []
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while frames.count < count {
            let read = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if read <= 0 { break }
            pending.append(contentsOf: buffer[..<read])
            while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                frames.append(Data(pending[..<newline]))
                pending = pending[(newline + 1)...]
            }
        }
        return frames
    }
}
//: @use-case:end infra.daemon.one_message_is_written_at_a_time

import Darwin
import Foundation
import Logging
import MCP
import System

/// ONE CONNECTION'S WIRE: newline-delimited JSON-RPC over a connected socket,
/// with writes that cannot splice into each other.
///
/// **The serialisation is the reason this type exists**, and it is not something
/// actor isolation gives you for free. A transport's `send` has to cope with a
/// short write — a socket buffer is finite and a 512 KiB reply does not fit in
/// one — and every way of coping suspends. The SDK's own stdio transport sleeps
/// inside the actor to wait for room, and an actor that suspends is an actor
/// another call may enter: a notification sent while a large reply was half
/// written went out INTO THE MIDDLE OF IT. Measured 2026-09-02 as a client-side
/// parse error at column 65538, one pipe buffer in.
///
/// So every write on a connection goes through one serial queue: a message is
/// written whole before the next begins, and each caller gets its own error
/// rather than somebody else's. A queue rather than the actor, because waiting
/// for room on a socket is a BLOCKING wait, and blocking on the cooperative pool
/// would spend one of its handful of threads per open connection.
///
/// ```
///   send(A) ──► takes the queue, writes A whole ──► returns
///   send(B) ──► waits for A ────────► writes B whole ──► returns
/// ```
public actor SocketTransport: Transport {
    public nonisolated let logger: Logger

    private let descriptor: Int32
    /// Whether this transport closes the descriptor when it disconnects. A
    /// daemon owns the sockets it accepted; a caller handing in a descriptor it
    /// manages itself says so.
    private let owningDescriptor: Bool
    private var isConnected = false
    private let messageStream: AsyncThrowingStream<Data, Swift.Error>
    private let messageContinuation: AsyncThrowingStream<Data, Swift.Error>.Continuation
    private var readingThread: Thread?
    /// One connection's writes, in order, off the cooperative pool. The QUEUE is
    /// the serialisation — a message is written whole before the next begins —
    /// and being a queue rather than an actor is what keeps a blocking wait for
    /// room off the threads every session's work shares.
    private let writes: DispatchQueue

    public init(descriptor: Int32, owningDescriptor: Bool = false, logger: Logger? = nil) {
        self.descriptor = descriptor
        self.owningDescriptor = owningDescriptor
        self.logger = logger ?? Logger(label: "cowork.transport.socket",
                                       factory: { _ in SwiftLogNoOpLogHandler() })
        writes = DispatchQueue(label: "cowork.transport.socket.writes.\(descriptor)")
        var continuation: AsyncThrowingStream<Data, Swift.Error>.Continuation!
        messageStream = AsyncThrowingStream { continuation = $0 }
        messageContinuation = continuation
    }

    public func connect() async throws {
        guard !isConnected else { return }
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) >= 0 else {
            throw MCPError.transportError(Errno(rawValue: CInt(errno)))
        }
        // A connection whose far end has gone must be an error this transport
        // reports, never a signal that kills a daemon serving six other
        // sessions.
        var on: Int32 = 1
        _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on,
                       socklen_t(MemoryLayout<Int32>.size))
        isConnected = true
        // A THREAD, NOT A TASK, and at seven sessions the difference is the
        // whole machine. The loop waits on the descriptor, and a wait inside a
        // `Task` occupies one of the cooperative pool's handful of threads for
        // as long as the connection lasts — so a daemon serving seven sessions
        // would spend seven of about ten threads on connections that are merely
        // open, before a single handler ran.
        let continuation = messageContinuation
        let reader = descriptor
        let thread = Thread { Self.readLoop(reader, into: continuation) }
        thread.stackSize = 512 * 1024
        thread.start()
        readingThread = thread
    }

    public func disconnect() async {
        guard isConnected else { return }
        isConnected = false
        readingThread?.cancel()
        messageContinuation.finish()
        if owningDescriptor { close(descriptor) }
    }

    public func receive() -> AsyncThrowingStream<Data, Swift.Error> { messageStream }

    /// Send one message, whole, after every message already claimed ahead of it.
    public func send(_ message: Data) async throws {
        guard isConnected else {
            throw MCPError.transportError(Errno(rawValue: ENOTCONN))
        }
        var framed = message
        framed.append(UInt8(ascii: "\n"))

        let descriptor = descriptor
        let queue = writes
        try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<Void, any Error>) in
            queue.async {
                if let error = Self.writeWhole(framed, to: descriptor) {
                    waiting.resume(throwing: MCPError.transportError(error))
                } else {
                    waiting.resume()
                }
            }
        }
    }

    /// Every byte, or the reason it stopped. Reached only from inside the serial
    /// queue, which — not isolation — is what makes it exclusive.
    private nonisolated static func writeWhole(_ data: Data, to descriptor: Int32) -> (any Error)? {
        var remaining = data
        while !remaining.isEmpty {
            let written = remaining.withUnsafeBytes {
                Darwin.write(descriptor, $0.baseAddress, $0.count)
            }
            if written > 0 {
                remaining = remaining.dropFirst(written)
                continue
            }
            if written < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                // Wait for room on the descriptor rather than for the clock. A
                // sleep here is what made the SDK's transport re-entrant; this
                // one blocks nothing but this one write, because the chain
                // already owns the wire.
                var waiting = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                _ = poll(&waiting, 1, 50)
                continue
            }
            if written < 0, errno == EINTR { continue }
            return Errno(rawValue: CInt(errno))
        }
        return nil
    }

    /// Complete messages, delimited by newlines, exactly as the protocol carries
    /// them.
    ///
    /// `nonisolated`, so waiting for the far end to say something never holds
    /// this transport's writes. The read side has no ordering hazard of its own —
    /// there is one reader — so it needs no isolation to be correct.
    private nonisolated static func readLoop(
        _ descriptor: Int32,
        into continuation: AsyncThrowingStream<Data, Swift.Error>.Continuation
    ) {
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while !Task.isCancelled {
            let read = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if read == 0 { break }                       // the session hung up
            if read < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR {
                    var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                    _ = poll(&waiting, 1, 50)
                    continue
                }
                break
            }
            pending.append(contentsOf: buffer[..<read])
            while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let message = pending[..<newline]
                pending = pending[(newline + 1)...]
                if !message.isEmpty { continuation.yield(Data(message)) }
            }
        }
        continuation.finish()
    }
}


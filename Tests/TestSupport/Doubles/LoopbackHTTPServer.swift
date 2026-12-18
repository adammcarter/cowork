import CoworkTransport
import Darwin
import Foundation

/// A loopback HTTP station a suite scripts one reply for.
///
/// It exists for the one thing a fake at the `CatalogueHTTP` seam cannot show:
/// what the REAL client does when a connection is cut with a status line read
/// and half a body delivered. Nothing here reaches a network — it binds
/// 127.0.0.1 on a kernel-chosen port and serves exactly one connection.
///
/// No thread and no queue: the listener and the connection are non-blocking,
/// and every wait is a suspension on the readiness loop the transport already
/// runs.
public actor LoopbackHTTPServer {
  /// What this station answers with.
  public enum Reply: Sendable {
    /// A whole response: status, a matching `Content-Length`, and the body.
    case whole(status: Int, body: String)
    /// A status line, a `Content-Length` promising more, part of the body,
    /// and then the connection dropped.
    case cutMidBody(status: Int, prefix: String, promising: Int)
  }

  /// Why a station could not be raised.
  public enum Failure: Error, Sendable {
    case couldNotListen(String)
  }

  private let reply: Reply
  private let delivered: @Sendable (Int) async -> Void
  private let waiter = Waiter()
  private var listener: Int32?
  private var connection: Int32?
  private var serving: Task<Void, Never>?
  public private(set) var requestBytes = Data()

  /// `delivered` returns once the reader has this many body bytes. A cut
  /// waits on it before the connection ends.
  public init(
    _ reply: Reply,
    delivered: @escaping @Sendable (Int) async -> Void = { _ in },
  ) {
    self.reply = reply
    self.delivered = delivered
  }

  /// Bind, listen, and begin serving. Answers the base URL to configure.
  public func start() throws -> String {
    let bound = try Self.boundToLoopback()
    guard listen(bound.descriptor, 4) == 0 else {
      close(bound.descriptor)
      throw Failure.couldNotListen("listen")
    }
    listener = bound.descriptor
    serving = Task { await self.serve(bound.descriptor) }
    return "http://127.0.0.1:\(bound.port)"
  }

  public func stop() async {
    serving?.cancel()
    if let connection {
      close(connection)
    }
    connection = nil
    if let listener {
      close(listener)
    }
    listener = nil
    await Readiness.shared.forget(waiter)
    await Readiness.shared.release(waiter)
  }

  private static func boundToLoopback() throws -> (descriptor: Int32, port: UInt16) {
    let bound = socket(AF_INET, SOCK_STREAM, 0)
    guard bound >= 0 else { throw Failure.couldNotListen("socket") }
    var reuse: Int32 = 1
    setsockopt(bound, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
    _ = fcntl(bound, F_SETFL, fcntl(bound, F_GETFL) | O_NONBLOCK)
    var wanted = sockaddr_in()
    wanted.sin_family = sa_family_t(AF_INET)
    wanted.sin_port = 0
    wanted.sin_addr.s_addr = inet_addr("127.0.0.1")
    let placed = withUnsafePointer(to: &wanted) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(bound, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    var named = sockaddr_in()
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let read = withUnsafeMutablePointer(to: &named) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(bound, $0, &length) }
    }
    guard placed == 0, read == 0 else {
      close(bound)
      throw Failure.couldNotListen("bind")
    }
    return (bound, UInt16(bigEndian: named.sin_port))
  }

  private func serve(_ bound: Int32) async {
    while !Task.isCancelled {
      let arrived = Darwin.accept(bound, nil, nil)
      if arrived >= 0 {
        _ = fcntl(arrived, F_SETFL, fcntl(arrived, F_GETFL) | O_NONBLOCK)
        connection = arrived
        await answer(on: arrived)
        // A HALF-close, and the descriptor is kept until `stop`. Closing a
        // socket outright while the request body is still unread sends a RST,
        // and a RST tells the peer's stack to throw away bytes it had already
        // received — which is exactly the evidence a cut-mid-body case exists
        // to observe. `shutdown` sends an orderly FIN instead.
        shutdown(arrived, SHUT_WR)
        return
      }
      guard errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR else { return }
      guard await Readiness.shared.readable(bound, as: waiter) == .ready else { return }
    }
  }

  private func answer(on connection: Int32) async {
    await readRequest(on: connection)
    switch reply {
    case let .whole(status, body):
      await write(head(status, length: body.utf8.count) + body, to: connection)
    case let .cutMidBody(status, prefix, promising):
      await write(head(status, length: promising) + prefix, to: connection)
      // The delivery and the cut are two events, and a receiver that sees them
      // as one has nothing to retain. Foundation surfaces a stream error the
      // moment it lands, and with the FIN in the same breath as the bytes it
      // can reach the reader first — so the connection ends only once the
      // reader says the bytes have arrived.
      await delivered(prefix.utf8.count)
    }
  }

  private func head(_ status: Int, length: Int) -> String {
    "HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\nContent-Length: \(length)\r\n\r\n"
  }

  /// The WHOLE request: headers and the body its `Content-Length` declares.
  /// Bytes left unread in the receive buffer are what turn a close into a RST.
  private func readRequest(on connection: Int32) async {
    var buffer = [UInt8](repeating: 0, count: 8192)
    while !complete(requestBytes) {
      let read = buffer.withUnsafeMutableBytes { Darwin.read(connection, $0.baseAddress, 8192) }
      if read > 0 {
        requestBytes.append(contentsOf: buffer[0 ..< read])
        continue
      }
      if read == 0 {
        return
      }
      guard errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR else { return }
      guard await Readiness.shared.readable(connection, as: waiter) == .ready else { return }
    }
  }

  /// Whether the headers have ended and the declared body has all arrived.
  private func complete(_ bytes: Data) -> Bool {
    let text = String(decoding: bytes, as: UTF8.self)
    guard let separator = text.range(of: "\r\n\r\n") else { return false }
    let head = text[text.startIndex ..< separator.lowerBound]
    let declared = head.split(separator: "\r\n")
      .first { $0.lowercased().hasPrefix("content-length:") }
      .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
    return text[separator.upperBound...].utf8.count >= declared
  }

  private func write(_ text: String, to connection: Int32) async {
    var pending = Array(text.utf8)[...]
    while !pending.isEmpty {
      let sent = pending.withUnsafeBytes { Darwin.write(connection, $0.baseAddress, $0.count) }
      if sent > 0 {
        pending = pending.dropFirst(sent)
        continue
      }
      guard errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR else { return }
      guard await Readiness.shared.writable(connection, as: waiter) == .ready else { return }
    }
  }
}

import CoworkToolKit
import CoworkTransport
import Foundation
internal import Logging
internal import MCP

// @use-case:tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#framing
/// The SDK's `Transport` over cowork's own byte channels.
///
/// Framing stays cowork's: a line longer than `LineFrames.ceiling` or nested
/// deeper than 64 is answered -32700 and the session goes on, where the SDK's
/// stdio transport would end the stream at 16 MiB. `RequestAdmission` refuses
/// what the SDK would otherwise admit, an answer too large for a frame is
/// replaced by -32603, and every answer that reaches the wire is acknowledged
/// to the host after it was written, never before.
actor ChannelTransport: Transport {
  nonisolated let logger = Logger(label: "cowork.sdk.channel") { _ in
    SwiftLogNoOpLogHandler()
  }

  private let input: any ByteChannel
  private let output: any ByteChannel
  private let wire: ConnectionWire
  private let rendering: any ResultRendering
  private let messages: AsyncThrowingStream<Data, any Error>
  private let delivery: AsyncThrowingStream<Data, any Error>.Continuation
  private var admission = RequestAdmission()
  private var reading: Task<Void, Never>?
  private var isConnected = false
  private var isClosed = false

  init(
    input: any ByteChannel,
    output: any ByteChannel,
    rendering: any ResultRendering,
  ) {
    self.input = input
    self.output = output
    self.rendering = rendering
    wire = ConnectionWire(over: output)
    (messages, delivery) = AsyncThrowingStream.makeStream()
  }

  func connect() async throws {
    guard !isClosed else { throw MCPError.connectionClosed }
    guard !isConnected else { throw MCPError.alreadyConnected }
    isConnected = true
    reading = Task {
      await read()
    }
  }

  func disconnect() async {
    isClosed = true
    delivery.finish()
    await input.letGo()
  }

  func send(
    _ data: Data,
    options _: TransportSendOptions,
  ) async throws {
    guard isConnected else { throw MCPError.notConnected }
    guard !isClosed else { throw MCPError.connectionClosed }

    let message = try? JSONDecoder().decode(JSON.self, from: data)
    if let message {
      admission.answered(message)
    }

    guard data.count <= LineFrames.ceiling else {
      let id = message?["id"] ?? .null
      try await write(RPCReply.error(-32603, "Answer exceeds frame ceiling", id: id))
      return
    }
    try await write(Array(data))
    if let message {
      await rendering.acknowledge(message)
    }
  }

  func receive() async -> AsyncThrowingStream<Data, any Error> {
    messages
  }

  /// Leaves both channels, after the SDK has finished with them.
  func letGo() async {
    isClosed = true
    delivery.finish()
    reading?.cancel()
    await output.letGo()
    await input.letGo()
  }

  private func read() async {
    var frames = LineFrames()
    for await chunk in await input.bytes() {
      for frame in frames.take(chunk) {
        await accept(frame)
      }
    }
    delivery.finish()
  }

  private func accept(_ frame: Framed) async {
    guard case let .message(line) = frame, let message = FrameJSON.read(line) else {
      try? await write(RPCReply.error(-32700, "Invalid JSON or frame"))
      return
    }
    switch admission.admit(message) {
    case .admitted:
      delivery.yield(Data(line.utf8))
    case let .refused(reply):
      try? await write(reply)
    }
  }

  private func write(_ reply: JSON) async throws {
    try await write(reply.bytes())
  }

  private func write(_ bytes: [UInt8]) async throws {
    guard !isClosed else { throw MCPError.connectionClosed }
    do {
      try await wire.send(bytes)
    } catch {
      isClosed = true
      delivery.finish()
      await input.letGo()
      throw MCPError.connectionClosed
    }
  }
}

// @use-case:end tools.sdk-session.the-official-sdk-answers-as-the-hand-rolled-server-does#framing

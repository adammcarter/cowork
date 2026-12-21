import CoworkTransport
import Foundation
import MCP
import TestSupport

/// Joins one end of the SDK's in-memory pair to a served session's byte
/// channels, so the SDK's own `Client` talks to cowork through the same
/// channel transport a real stdio caller reaches.
///
/// Each message the client sends arrives on the session's input as one line;
/// each whole line the session writes reaches the client as one message. When
/// the client hangs up, the session's input hangs up with it.
struct ChannelBridge {
  private let inbound: Task<Void, Never>
  private let outbound: Task<Void, Never>

  init(
    _ end: InMemoryTransport,
    input: MemoryChannel,
    output: MemoryChannel,
  ) async throws {
    try await end.connect()
    let messages = await end.receive()
    inbound = Task {
      do {
        for try await message in messages {
          input.arrive(Array(message) + [UInt8(ascii: "\n")])
        }
      } catch {
        // The client hung up: the session hears that as its input ending.
      }
      input.hangUp()
    }
    outbound = Task {
      var frames = LineFrames()
      var seen = 0
      while await output.until({ $0.pushed.count > seen }) {
        let written = output.pushed
        for case let .message(line) in frames.take(written[seen...]) {
          try? await end.send(Data(line.utf8))
        }
        seen = written.count
      }
    }
  }

  /// Stops carrying messages either way.
  func close() {
    inbound.cancel()
    outbound.cancel()
  }
}

/// ONE CONNECTION'S WIRE: whole messages out, whole messages in.
///
/// The serialisation is the reason this type exists. Every write on a
/// connection goes through one `Serialising`, so a message is written whole
/// before the next begins and each caller gets its own error rather than
/// somebody else's. Everything it leans on is a protocol, so the rule is
/// provable by handing it a channel that takes four bytes at a time.
public struct ConnectionWire: Sendable {
  private let channel: any ByteChannel
  private let writes: any Serialising

  public init(over channel: any ByteChannel, through writes: any Serialising = WriteTurns()) {
    self.channel = channel
    self.writes = writes
  }

  /// Send one message, whole, after every message already claimed ahead of it.
  public func send(_ message: [UInt8]) async throws(WireFault) {
    let framed = message + [UInt8(ascii: "\n")]
    let channel = channel
    if let fault = await writes.inOrder({ await Self.writeWhole(framed, to: channel) }) {
      throw fault
    }
  }

  /// Every byte, or the reason it stopped. Reached only from inside the
  /// serialiser, which — not isolation — is what makes it exclusive: the turn
  /// is held across the wait for room, so nothing else writes meanwhile.
  private static func writeWhole(
    _ bytes: [UInt8],
    to channel: any ByteChannel,
  ) async -> WireFault? {
    var from = bytes.startIndex
    while from < bytes.endIndex {
      do {
        let taken = try await channel.push(bytes[from...])
        guard taken > 0 else {
          /// No room is a WAIT, never a truncated message and never an error.
          await channel.waitForRoom()
          continue
        }
        from += taken
      } catch {
        return error
      }
    }
    return nil
  }
}

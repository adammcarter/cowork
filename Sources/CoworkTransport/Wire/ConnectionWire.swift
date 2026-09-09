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
  private let outboundBudget: Int

  public init(
    over channel: any ByteChannel,
    through writes: any Serialising = WriteTurns(),
    outboundBudget: Int = LineFrames.ceiling,
  ) {
    self.outboundBudget = max(1, min(outboundBudget, LineFrames.ceiling))
    self.channel = channel
    self.writes = writes
  }

  /// Send one message, whole, after every message already claimed ahead of it.
  public func send(_ message: [UInt8]) async throws(WireFault) {
    let channel = channel
    let limit = outboundBudget
    if let fault = await writes.inOrder({
      if let fault = await Self.writeWhole(message, to: channel, budget: limit) {
        return fault
      }
      return await Self.writeWhole([10], to: channel, budget: limit)
    }) {
      throw fault
    }
  }

  /// Encoding belongs inside the turn. Waiting callers retain their semantic
  /// input, never another encoded frame. Caller-owned byte arrays passed to the
  /// convenience overload remain the caller's allocation (Swift COW).
  public func send(
    _ encode: @escaping @Sendable () async -> [UInt8]?,
  ) async throws(WireFault) {
    let channel = channel
    let limit = outboundBudget
    if let fault = await writes.inOrder({
      guard !Task.isCancelled else { return .theWireHasBeenLetGo }
      guard let message = await encode() else { return .theWireHasBeenLetGo }
      guard message.count <= limit else {
        return .outboundBudgetExceeded(bytes: message.count, limit: limit)
      }
      if let fault = await Self.writeWhole(message, to: channel, budget: limit) {
        return fault
      }
      return await Self.writeWhole([10], to: channel, budget: limit)
    }) {
      throw fault
    }
  }

  /// Every byte, or the reason it stopped. Reached only from inside the
  /// serialiser, which — not isolation — is what makes it exclusive: the turn
  /// is held across the wait for room, so nothing else writes meanwhile.
  private static func writeWhole(
    _ bytes: [UInt8],
    to channel: any ByteChannel,
    budget: Int,
  ) async -> WireFault? {
    var from = bytes.startIndex
    while from < bytes.endIndex {
      guard !Task.isCancelled else { return .theWireHasBeenLetGo }
      do {
        let end = from + min(budget, bytes.endIndex - from)
        let taken = try await channel.push(bytes[from ..< end])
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

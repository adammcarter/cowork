import CoworkDaemon
import CoworkTransport

/// THE DEFECT, kept alive on purpose: a wire with no serialisation.
///
/// It is the shape the SDK's own stdio transport has — cope with a short write
/// by suspending, inside something another caller may then enter — and on
/// 2026-09-02 that shape sent a notification INTO THE MIDDLE of a half-written
/// 512 KiB reply, which the client saw as a parse error one pipe buffer in.
///
/// It is here so that the row proving `ConnectionWire` cannot splice is proved
/// against something that CAN. A test that has never seen the failure it
/// forbids is a test nobody knows the sensitivity of.
public struct NaiveWire: Sendable {
  private let channel: any ByteChannel

  public init(over channel: any ByteChannel) {
    self.channel = channel
  }

  public func send(_ message: [UInt8]) async throws(WireFault) {
    let framed = message + [UInt8(ascii: "\n")]
    var from = framed.startIndex
    while from < framed.endIndex {
      let taken = try await channel.push(framed[from...])
      from += taken
      guard from < framed.endIndex else { break }
      /// THE SUSPENSION, with no turn held across it. Whoever is waiting to
      /// write gets in here, and the rest of this message follows whatever
      /// they wrote.
      await Task.yield()
    }
  }
}

import Foundation

/// BYTES IN, WHOLE MESSAGES OUT.
///
/// A socket read boundary has no relationship to a message boundary: one
/// message can arrive in forty pieces and forty can arrive in one read. This is
/// the difference between a protocol and a stream of bytes that happens to look
/// like one, and it is a plain value with no socket anywhere near it, so every
/// rule about it is provable by handing it bytes.
public struct LineFrames: Sendable {
  /// The most one message may hold. Four megabytes is far past any hello or
  /// ask cowork has, and far short of what a connection could otherwise make
  /// the daemon buffer by never sending a newline.
  public static let ceiling = 4 * 1024 * 1024

  /// Bytes arrived that are not yet a message. Nothing is delivered from here
  /// until a newline says where the message stops.
  public var held: Int {
    pending.count
  }

  private var pending: [UInt8] = []
  /// How much of `pending` is already known to hold no newline. An arrival is
  /// searched from here, so a long message costs one look at each byte rather
  /// than a look at everything held so far on every read.
  private var searched = 0
  /// A refusal consumes a whole line, even when its newline arrives later.
  private var discarding = false
  private let ceiling: Int

  public init(ceiling: Int = LineFrames.ceiling) {
    self.ceiling = ceiling
  }

  /// What this arrival completed, in the order it completed it.
  public mutating func take(_ arrival: some Sequence<UInt8>) -> [Framed] {
    var incoming = arrival.makeIterator()
    if discarding {
      while let byte = incoming.next() {
        if byte == UInt8(ascii: "\n") {
          discarding = false
          break
        }
      }
      guard !discarding else { return [] }
    }
    pending.append(contentsOf: IteratorSequence(incoming))
    var framed: [Framed] = []
    var start = pending.startIndex
    while let newline = pending[searched...].firstIndex(of: UInt8(ascii: "\n")) {
      let line = Array(pending[start ..< newline])
      start = newline + 1
      searched = start
      /// An empty line is not a message. Both ends write one message per line
      /// and neither writes a blank one, so a blank is padding and reaches
      /// nobody rather than becoming an ask nobody made.
      guard !line.isEmpty else { continue }
      framed.append(message(of: line))
    }
    /// The messages taken leave together, so many in one arrival move what
    /// follows them once, not once each.
    pending.removeSubrange(..<start)
    searched = pending.count
    /// A line with no end to it yet. Past the ceiling it is refused and DROPPED
    /// — holding it would be exactly the thing the ceiling exists to stop.
    if pending.count > ceiling {
      framed.append(.refused(.aLineTooLongToBeAMessage(bytes: pending.count)))
      pending = []
      searched = 0
      discarding = true
    }
    return framed
  }

  private func message(of line: [UInt8]) -> Framed {
    guard line.count <= ceiling else {
      return .refused(.aLineTooLongToBeAMessage(bytes: line.count))
    }
    /// Validated rather than decoded. `String(decoding:as:)` REPAIRS bad bytes
    /// into a replacement character, which turns a message nobody sent into
    /// one the daemon acts on, and does it silently. This one answers nothing
    /// at all rather than answering something else.
    guard let said = String(bytes: line, encoding: .utf8) else {
      return .refused(.bytesThatAreNotText(bytes: line.count))
    }
    return .message(said)
  }
}

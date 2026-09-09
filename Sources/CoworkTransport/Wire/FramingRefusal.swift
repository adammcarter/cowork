/// Why one LINE was not a message.
///
/// Refusing a line is never refusing the connection: a session that sends one
/// bad message still has an hour-long worker running, and taking its cowork
/// away over a stray byte would cost it that worker. So every one of these has
/// a name a person reads, and the connection carries on.
public enum FramingRefusal: Error, Equatable, CustomStringConvertible {
  /// More bytes than a message may hold arrived without a newline between
  /// them. A reader with no ceiling is a reader one connection can hand the
  /// whole of the machine's memory to, one byte at a time.
  case aLineTooLongToBeAMessage(bytes: Int)
  /// The bytes are not valid text. Repairing them into a replacement character
  /// would turn a message nobody sent into one the daemon acts on, silently.
  case bytesThatAreNotText(bytes: Int)
  /// Text, but not anything cowork says.
  case notSomethingCoworkSays(String)

  package var bounded: FramingRefusal {
    if case let .notSomethingCoworkSays(value) = self {
      return .notSomethingCoworkSays(ClientExcerpt.of(value))
    }
    return self
  }

  public var description: String {
    switch self {
    case let .aLineTooLongToBeAMessage(bytes):
      "a message of \(bytes) bytes arrived with no end to it, and cowork will not hold it"
    case let .bytesThatAreNotText(bytes):
      "\(bytes) bytes arrived that are not text, and cowork will not guess at them"
    case let .notSomethingCoworkSays(said):
      "cowork could not read this as anything it says: \(ClientExcerpt.of(said))"
    }
  }
}

/// Whether the client that would read an answer has gone.
///
/// A worker's LAST call is the one its harness is most likely to interrupt:
/// `finish` runs exactly as the harness winds down and closes its child
/// servers' stdin. A server that treated end-of-input as "stop everything"
/// abandoned that call — the statement unwritten, the reply unsent, and the
/// worker unable to tell which of the two had happened.
///
/// So end of input is announced rather than acted on, and the two sides do
/// different things with it: the transport finishes answering what it already
/// admitted, and a tool that is waiting on a PERSON stops waiting, because
/// nobody is listening any more.
public protocol HangUpNoticing: Sendable {
  var readerHasGone: Bool { get async }
  func hangUp() async
}

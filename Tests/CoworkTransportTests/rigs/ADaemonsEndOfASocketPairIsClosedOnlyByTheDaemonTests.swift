import CoworkTransport
import Darwin
import Testing
import TestSupport

/// A socket pair hands one end to a daemon's session and keeps the other for
/// the test. The end it hands over is the session's to close: a pair that
/// closed it when the pair went would free a number the session still writes
/// to, and its next write — a daemon's `leaving` greeting at a stop — would
/// land in whatever connection the kernel handed that number to next.
@Suite("a daemon's end of a socket pair is closed only by the daemon", .timeLimit(.minutes(1)))
struct ADaemonsEndOfASocketPairIsClosedOnlyByTheDaemonTests {
  @Test func `the daemon's end outlives the pair that made it`() async {
    let end: DescriptorChannel
    let number: Int32
    let identity: SocketIdentity
    do {
      let pair = SocketPair()
      end = pair.daemonsEnd()
      number = pair.mine
      identity = SocketIdentity(of: number)
    }
    #expect(identity.still(describes: number), "the pair closed an end the daemon still held")
    await end.letGo()
  }

  @Test func `letting the daemon's end go closes it`() async {
    let end: DescriptorChannel
    let number: Int32
    let identity: SocketIdentity
    do {
      let pair = SocketPair()
      end = pair.daemonsEnd()
      number = pair.mine
      identity = SocketIdentity(of: number)
    }
    await end.letGo()
    #expect(!identity.still(describes: number))
  }
}

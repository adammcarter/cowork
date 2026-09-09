import CoworkDaemon
import CoworkTransport
import Foundation

/// `Listening` with no socket: the test hands channels in.
///
/// It keeps a table of what is at each address, because two of the rules about
/// taking an address are rules about FILES — litter from a daemon that died is
/// cleared, and a serving daemon's socket is never touched — and a fake with no
/// files could answer neither. The same contract runs against this and against
/// the real listener.
public actor MemoryListener: Listening {
  /// Every address this listener was asked to take, in order. A daemon that
  /// lost the race must appear here NOT AT ALL.
  public private(set) var takes: [String] = []
  /// What was cleared out of the way, in order.
  public private(set) var cleared: [String] = []
  public private(set) var releases = 0
  public private(set) var refusal: SocketRefusal?

  public func failAccepting(with refusal: SocketRefusal) {
    self.refusal = refusal
    arriving?.finish()
  }

  /// Addresses with a socket file at them that nobody is serving through.
  private var litter: Set<String> = []
  /// Addresses this listener cannot have, by name.
  private var refusals: [String: SocketRefusal] = [:]
  private var waiting: [any ByteChannel] = []
  private var arriving: AsyncStream<any ByteChannel>.Continuation?
  private let startedAccepting = Suspension()
  private let journal: DaemonJournal?

  public init(journal: DaemonJournal? = nil) {
    self.journal = journal
  }

  public func take(_ address: SocketAddress) async throws(SocketRefusal) {
    takes.append(address.path)
    await journal?.note("take")
    if let refusal = refusals[address.path] {
      throw refusal
    }
    if litter.remove(address.path) != nil {
      cleared.append(address.path)
    }
  }

  public func connections() async -> AsyncStream<any ByteChannel> {
    let (stream, continuation) = AsyncStream<any ByteChannel>.makeStream()
    for channel in waiting {
      continuation.yield(channel)
    }
    waiting = []
    if releases > 0 {
      continuation.finish()
    }
    arriving = continuation
    await startedAccepting.release()
    return stream
  }

  /// Taking the address precedes installing the stream; failure injection waits for both.
  public func waitUntilAccepting() async {
    await startedAccepting.wait()
  }

  public func letGo() async {
    releases += 1
    await journal?.note("release")
    arriving?.finish()
  }

  // MARK: - What the test arranges

  /// A socket file a daemon that died left behind.
  public func leftByADeadCowork(at path: String) {
    litter.insert(path)
  }

  /// An address this listener will not be given, and why.
  public func refuse(_ path: String, with refusal: SocketRefusal) {
    refusals[path] = refusal
  }

  /// A connection arrives. Handed after the way in was let go, it reaches
  /// nobody — which IS the rule a retiring daemon leans on.
  public func hand(_ channel: any ByteChannel) {
    guard releases == 0 else { return }
    if let arriving {
      arriving.yield(channel)
    } else {
      waiting.append(channel)
    }
  }

  /// Whether a socket file is still sitting at this address.
  public func hasLitter(at path: String) -> Bool {
    litter.contains(path)
  }
}

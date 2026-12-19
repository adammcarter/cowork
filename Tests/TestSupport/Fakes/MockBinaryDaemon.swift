import CoworkContract
import CoworkFailures
import CoworkTools
import CoworkTransport

public actor MockBinaryDaemon: DaemonCalling, LinkEnding, Changing {
  public nonisolated let changes = Tally()
  public private(set) var hellos: [SessionHello] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var acknowledgements = 0 {
    didSet { changes.add("changed") }
  }

  /// Each acknowledgement as `<dispatch id>#<count>`, in the order it came.
  public private(set) var shown: [String] = [] {
    didSet { changes.add("changed") }
  }

  /// Every ask this daemon answered, in order.
  public private(set) var asks = 0
  /// How many times it was asked to retire if alone. It always is.
  public private(set) var retireAsks = 0
  public private(set) var closes = 0 {
    didSet { changes.add("changed") }
  }

  private var gone = false
  private var end = LinkEnd.lost
  private var breaksNextCall = false
  private var endings: [CheckedContinuation<LinkEnd, Never>] = []

  let greeting: Greeting
  public init(greeting: Greeting = .serving(notes: [], resuming: [])) {
    self.greeting = greeting
  }

  public func attach(_ hello: SessionHello) -> Greeting {
    hellos.append(hello)
    return greeting
  }

  public func call(_ ask: SessionAsk) throws -> RegistryResult {
    guard !gone, !breaksNextCall else {
      breaksNextCall = false
      throw WireFault.theFarEndHasGone
    }
    asks += 1
    if case .retireIfAlone = ask {
      retireAsks += 1
      return .retired
    }
    if case let .showed(_, id, count) = ask {
      acknowledgements += 1
      shown.append("\(id.value)#\(count)")
    }
    return .failed(DaemonRefusal.requestMalformed("fake").said)
  }

  public func ended() async -> LinkEnd {
    guard !gone else { return end }
    return await withCheckedContinuation { endings.append($0) }
  }

  /// The daemon says it is leaving on purpose, then the far end goes.
  public func leave() {
    end = .leftOnPurpose
    hangUp()
  }

  /// The next call fails as a broken wire while the link itself stays up, as
  /// a call does that was in flight when its daemon went.
  public func breakNextCall() {
    breaksNextCall = true
  }

  /// The far end goes: every later call fails as a broken wire.
  public func hangUp() {
    gone = true
    let ending = endings
    endings.removeAll()
    for continuation in ending {
      continuation.resume(returning: end)
    }
  }

  public func close() {
    closes += 1
    hangUp()
  }
}

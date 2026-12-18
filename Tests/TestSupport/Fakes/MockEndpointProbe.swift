import CoworkBackends
import Foundation

/// A probe that answers from a script and remembers what it was asked to send.
///
/// Records the request rather than only the reply, because half of what these
/// rows prove is about the request: one GET, no body, an Authorization header
/// only where a credential is declared, and never a second call to a redirect's
/// host.
public actor MockEndpointProbe: EndpointProbing, Changing {
  public nonisolated let changes = Tally()
  public private(set) var requests: [URLRequest] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var bounds: [Duration] = []
  public private(set) var mostConcurrent = 0
  private var answers: [String: EndpointReach]
  private let fallback: EndpointReach
  /// How long each probe pretends to take, so a hanging endpoint can be
  /// measured without one.
  private let delay: [String: Duration]
  private let gate: Suspension?
  /// The dial a delayed probe waits on. Left alone, one nobody turns: a
  /// delayed probe then hangs until whoever asked gives up on it.
  private let clock: any Clock<Duration>
  private var running = 0

  public init(
    answers: [String: EndpointReach] = [:],
    fallback: EndpointReach = .answered(status: 200),
    delay: [String: Duration] = [:],
    gate: Suspension? = nil,
    clock: any Clock<Duration> = ManualClock(),
  ) {
    self.answers = answers
    self.fallback = fallback
    self.delay = delay
    self.gate = gate
    self.clock = clock
  }

  /// Changes what one host says from here on, so two calls can observe an
  /// endpoint that went away between them.
  public func answer(_ host: String, with reach: EndpointReach) {
    answers[host] = reach
  }

  public func probe(_ request: URLRequest, within bound: Duration) async -> EndpointReach {
    requests.append(request)
    bounds.append(bound)
    running += 1
    mostConcurrent = max(mostConcurrent, running)
    defer { running -= 1 }
    await gate?.wait()
    let host = request.url?.host ?? ""
    if let wait = delay[host] {
      try? await clock.sleep(for: min(wait, bound))
    }
    return answers[host] ?? fallback
  }
}

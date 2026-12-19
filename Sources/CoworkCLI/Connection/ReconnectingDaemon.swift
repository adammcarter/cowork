import CoworkContract
import CoworkDaemon
import CoworkTools
import CoworkTransport

// @use-case:binary.connection.a-session-follows-its-lost-daemon-to-the-next#follow
/// The session's daemon, whichever one that is now.
///
/// It watches its link, and the moment that link is lost without the session
/// closing it, it connects again with the hello the session first gave,
/// starting a daemon where none serves. It does so at once rather than on the
/// next call, because a detached worker outlives its daemon only for as long
/// as it runs: a successor that comes up while it still runs adopts it and
/// sees its end, one that comes up after finds nothing left to prove.
///
/// A daemon that said it was leaving on purpose is not followed: a stop stays
/// stopped until the session is next asked for something, and that call
/// connects as a fresh session would.
///
/// A call is never sent twice. One that was on the old link when it broke
/// fails as a broken wire; only the calls after it reach the next daemon.
actor ReconnectingDaemon: DaemonCalling {
  private typealias Connecting = Task<any DaemonLink, any Error>

  private let connector: any DaemonConnecting
  private let hello: SessionHello
  /// Nil while dormant: the last link ended on purpose and nothing has asked
  /// for another since.
  private var link: Connecting?
  private var follower: Task<Void, Never>?
  private var isClosed = false

  private init(
    _ first: any DaemonLink,
    hello: SessionHello,
    connector: any DaemonConnecting,
  ) {
    self.connector = connector
    self.hello = hello
    link = Task { first }
  }

  /// A daemon that follows `first` to whichever daemon serves next.
  static func following(
    _ first: any DaemonLink,
    hello: SessionHello,
    connector: any DaemonConnecting,
  ) async -> ReconnectingDaemon {
    let daemon = ReconnectingDaemon(
      first,
      hello: hello,
      connector: connector,
    )
    await daemon.follow()
    return daemon
  }

  /// Whether no link is held: the last one ended on purpose, and the next call
  /// connects.
  var isDormant: Bool {
    link == nil
  }

  /// What is watching the link now, so a test can wait for it to decide.
  func watcher() -> Task<Void, Never>? {
    follower
  }

  func attach(_ hello: SessionHello) async throws -> Greeting {
    try await current().attach(hello)
  }

  func call(_ ask: SessionAsk) async throws -> RegistryResult {
    try await current().call(ask)
  }

  func close() async {
    guard !isClosed else { return }
    isClosed = true
    link?.cancel()
    follower?.cancel()
    if let current = try? await link?.value {
      await current.close()
    }
    await follower?.value
  }

  private func follow() {
    guard let first = link else { return }
    follower = Task { await self.watch(first) }
  }

  /// The link a call goes to, connecting first when dormant. A connect that
  /// failed is tried once more for this call, unless another call has already
  /// started a newer one.
  private func current() async throws -> any DaemonLink {
    guard !isClosed else { throw WireFault.theWireHasBeenLetGo }
    let pending = link ?? reconnect()
    do {
      return try await pending.value
    } catch {
      guard !isClosed else { throw error }
      let next = link == pending ? reconnect() : link ?? reconnect()
      return try await next.value
    }
  }

  @discardableResult
  private func reconnect() -> Connecting {
    let next: Connecting = Task { [connector, hello] in
      try await connector.connect(hello)
    }
    link = next
    follower = Task { await self.watch(next) }
    return next
  }

  private func watch(_ pending: Connecting) async {
    guard let current = try? await pending.value else { return }
    let end = await current.ended()
    guard !isClosed, link == pending else { return }
    // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#dormant
    // Decided before the old link is let go, so whoever sees it closed sees
    // the decision made.
    switch end {
    case .lost: reconnect()
    case .leftOnPurpose: link = nil
    }
    // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#dormant
    await current.close()
  }
}

// @use-case:end binary.connection.a-session-follows-its-lost-daemon-to-the-next#follow

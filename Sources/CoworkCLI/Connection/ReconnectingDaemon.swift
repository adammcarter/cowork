import CoworkDaemon
import CoworkTools
import CoworkTransport

// @use-case:binary.connection.a-session-follows-its-lost-daemon-to-the-next#follow
/// The session's daemon, whichever one that is now.
///
/// It watches its link, and the moment that link ends without the session
/// closing it, it connects again with the hello the session first gave,
/// starting a daemon where none serves. It does so at once rather than on the
/// next call, because a detached worker outlives its daemon only for as long
/// as it runs: a successor that comes up while it still runs adopts it and
/// sees its end, one that comes up after finds nothing left to prove.
///
/// A call is never sent twice. One that was on the old link when it broke
/// fails as a broken wire; only the calls after it reach the next daemon.
actor ReconnectingDaemon: DaemonCalling {
  private typealias Connecting = Task<any DaemonLink, any Error>

  private let connector: any DaemonConnecting
  private let hello: SessionHello
  private var link: Connecting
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

  func attach(_ hello: SessionHello) async throws -> Greeting {
    try await current().attach(hello)
  }

  func call(_ ask: SessionAsk) async throws -> RegistryResult {
    try await current().call(ask)
  }

  func close() async {
    guard !isClosed else { return }
    isClosed = true
    link.cancel()
    follower?.cancel()
    if let current = try? await link.value {
      await current.close()
    }
    await follower?.value
  }

  private func follow() {
    let first = link
    follower = Task { await self.watch(first) }
  }

  /// The link a call goes to. A connect that failed is tried once more for
  /// this call, unless another call has already started a newer one.
  private func current() async throws -> any DaemonLink {
    let pending = link
    do {
      return try await pending.value
    } catch {
      guard !isClosed else { throw error }
      if link == pending {
        reconnect()
      }
      return try await link.value
    }
  }

  private func reconnect() {
    let next: Connecting = Task { [connector, hello] in
      try await connector.connect(hello)
    }
    link = next
    follower = Task { await self.watch(next) }
  }

  private func watch(_ pending: Connecting) async {
    guard let current = try? await pending.value else { return }
    await current.ended()
    guard !isClosed, link == pending else { return }
    await current.close()
    reconnect()
  }
}

// @use-case:end binary.connection.a-session-follows-its-lost-daemon-to-the-next#follow

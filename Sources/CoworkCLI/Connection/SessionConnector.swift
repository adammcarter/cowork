import CoworkDaemon
import CoworkTools
import CoworkTransport

public struct SessionConnector: DaemonConnecting {
  let host: any BinaryConnecting
  let delay: Duration
  let attempts: Int
  let clock: any Clock<Duration>
  /// How many tries a given-up connect makes to reach the daemon it started.
  let retiring: Int
  public init(
    host: any BinaryConnecting,
    delay: Duration = .milliseconds(250),
    attempts: Int = 57600,
    clock: any Clock<Duration> = ContinuousClock(),
    retiring: Int = 40,
  ) {
    self.host = host
    self.delay = delay
    self.attempts = attempts
    self.clock = clock
    self.retiring = retiring
  }

  public func connect(_ hello: SessionHello) async throws -> any DaemonLink {
    var started = false
    do {
      return try await connect(hello, started: &started)
    } catch {
      // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#given-up
      // A connect given up part-way, as a closing session's is, asks the
      // daemon it started to retire. The daemon decides: it stays for any
      // other session that has attached to it meanwhile.
      if started, Task.isCancelled {
        await askToRetire(hello)
      }
      // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#given-up
      throw error
    }
  }

  /// Run apart from the cancelled connect, which can no longer wait or ask,
  /// and bounded: a daemon that never comes up, or has already ended, is
  /// asked nothing.
  private func askToRetire(_ hello: SessionHello) async {
    await Task { [host, clock, delay, retiring] in
      for _ in 0 ..< retiring {
        guard await host.startupStatus() == nil else { return }
        if let client = try? await host.open(hello) {
          if case .serving? = try? await client.attach(hello) {
            _ = try? await client.call(.retireIfAlone(request: "retire-if-alone"))
          }
          await client.close()
          return
        }
        try? await clock.sleep(for: delay)
      }
    }.value
  }

  private func connect(
    _ hello: SessionHello,
    started: inout Bool,
  ) async throws -> any DaemonLink {
    for _ in 0 ..< attempts {
      try Task.checkCancellation()
      if let client = try await host.open(hello) {
        let greeting: Greeting
        do {
          greeting = try await client.attach(hello)
        } catch {
          await client.close()
          try await clock.sleep(for: delay)
          continue
        }
        switch greeting {
        case .serving:
          if Task.isCancelled {
            await client.close()
            throw CancellationError()
          }
          return AttachedDaemon(client, greeting: greeting)
        case let .refused(message, status):
          await client.close()
          throw BinaryFailure(message: message, status: status)
        case .retiring, .leaving:
          await client.close()
          started = false
        }
      } else if started {
        if let status = await host.startupStatus(), status != 0 {
          throw BinaryFailure(
            message: "cowork: daemon could not start (exit \(status)); "
              + "run `cowork serve` to see its reason",
            status: status,
          )
        }
      } else {
        try Task.checkCancellation()
        try await host.start(hello)
        started = true
      }
      try await clock.sleep(for: delay)
    }
    throw BinaryFailure(
      message: "cowork: no cowork became available to serve this session",
      status: 69,
    )
  }
}

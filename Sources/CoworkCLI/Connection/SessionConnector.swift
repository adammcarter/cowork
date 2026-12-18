import CoworkDaemon
import CoworkTools
import CoworkTransport

public struct SessionConnector: DaemonConnecting {
  let host: any BinaryConnecting
  let delay: Duration
  let attempts: Int
  let clock: any Clock<Duration>
  public init(
    host: any BinaryConnecting,
    delay: Duration = .milliseconds(250),
    attempts: Int = 57600,
    clock: any Clock<Duration> = ContinuousClock(),
  ) {
    self.host = host
    self.delay = delay
    self.attempts = attempts
    self.clock = clock
  }

  public func connect(_ hello: SessionHello) async throws -> any DaemonLink {
    var started = false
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
        case .serving: return AttachedDaemon(client, greeting: greeting)
        case let .refused(message, status):
          await client.close()
          throw BinaryFailure(message: message, status: status)
        case .retiring:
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

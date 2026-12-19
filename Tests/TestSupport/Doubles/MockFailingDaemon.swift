import CoworkContract
import CoworkDaemon
import CoworkTools
import CoworkTransport

/// A daemon every ask of which fails one way: answered with a failure the
/// daemon said, or thrown out of the call as the error itself, the way a wire
/// that broke or a store that would not read reaches a tool.
public actor MockFailingDaemon: DaemonCalling {
  private let outcome: Result<RegistryResult, any Error>
  public private(set) var asks = 0

  /// Answers every ask with `result`.
  public init(answering result: RegistryResult) {
    outcome = .success(result)
  }

  /// Throws `error` out of every ask.
  public init(throwing error: any Error) {
    outcome = .failure(error)
  }

  public func attach(_: SessionHello) -> Greeting {
    .serving(notes: [], resuming: [])
  }

  public func call(_: SessionAsk) throws -> RegistryResult {
    asks += 1
    return try outcome.get()
  }

  public func close() {}
}

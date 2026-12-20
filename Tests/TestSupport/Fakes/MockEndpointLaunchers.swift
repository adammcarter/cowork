import CoworkBackends
import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkWorkers
import Foundation

/// `LauncherMaking` whose launchers send every dispatch to the endpoint row
/// `p` through the real provider launcher, at a station that answers only
/// once its own dial is turned.
///
/// Left alone, the station is a backend that took the request and then said
/// nothing more: a stall that ends only when the receive is cancelled, as a
/// real socket's does. Nothing here waits on real time.
public struct MockEndpointLaunchers: LauncherMaking {
  /// How far the station's dial must turn before it answers.
  public static let answerAfter: Duration = .seconds(1)
  public static let completion = """
  {"choices":[{"message":{"role":"assistant","content":"answer"},"finish_reason":"stop"}]}
  """

  /// What the launchers' own waits run on.
  public let clock = ManualClock()
  /// What the station's answer waits on. Never turned, the station stalls.
  public let station: ManualClock
  private let http: MockCatalogueHTTP
  private let records: any RecordStoring
  private let output: any OutputStoring

  public init(records: any RecordStoring, output: any OutputStoring) {
    let station = ManualClock()
    self.station = station
    self.records = records
    self.output = output
    http = MockCatalogueHTTP { _ in
      try await station.sleep(for: Self.answerAfter)
      return CatalogueHTTPReply(status: 200, body: Data(Self.completion.utf8))
    }
  }

  public func launcher(
    for _: any ConfigurationDescribing, credentials: any Credentials,
  ) async -> any Launching {
    providerLauncher(
      configuration: BackendFixtures.provider(),
      relay: providerRelay(http: http, credentials: credentials),
      records: records,
      output: output,
      clock: clock,
    )
  }

  /// One dispatch to the endpoint row, naming the model a row needs.
  public static func request(_ number: Int) -> LaunchRequest {
    LaunchRequest(
      id: DaemonStage.id(number),
      intent: "endpoint \(number)",
      origin: Origin(session: "an-impostor"),
      invocation: InvocationRequest(task: "q", model: "model"),
    )
  }
}

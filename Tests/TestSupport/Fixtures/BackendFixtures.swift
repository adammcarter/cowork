import CoworkBackends
import CoworkConfig
import CoworkWorkers
import Foundation

public enum BackendFixtures {
  public static func cli(source: ModelListSource? = .commandOutput) -> CLI {
    var cli = CLI(
      executable: "/bin/sh",
      args: ["{task}"],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    )
    cli.models = source.map { ModelListing(source: $0, args: ["--models"]) }
    return cli
  }

  public static func config(cli: CLI = cli()) -> Configuration {
    Configuration(schemaVersion: 1, general: General(attachment: .detached), clis: ["c": cli])
  }

  public static func provider(path: String? = "/models", credential: CredentialReference? = nil)
    -> Configuration
  {
    Configuration(schemaVersion: 1, general: General(attachment: .detached), providers: [
      "p": Provider(
        kind: .openAICompatible,
        baseURL: "https://example.invalid/v1",
        modelsPath: path,
        credential: credential,
      ),
    ])
  }

  public static func reply(_ text: String, ending: String = "exit:0") -> BackendProgramResult {
    BackendProgramResult(output: Data(text.utf8), ending: ending)
  }

  public static func service(
    programs: any BackendProgramRunning = MockBackendProgram(),
    http: any CatalogueHTTP = MockCatalogueHTTP(),
    probes: any EndpointProbing = MockEndpointProbe(),
    credentials: any Credentials = EnvironmentCredentials([:]),
    bounds: BackendBounds = BackendBounds(),
  )
    -> any BackendServing
  {
    backendServices(
      programs: programs,
      http: http,
      probes: probes,
      credentials: credentials,
      // The service's deadlines on a dial nobody turns. On the wall clock a
      // bound falls due whenever the machine is slow enough, and a suite about
      // anything else fails as a timeout; a suite about a bound builds the
      // service with a clock it turns.
      clock: ManualClock(),
      bounds: bounds,
    )
  }

  /// A snapshot of endpoint rows, keyed by name, each on its own host so a probe
  /// can be scripted per row.
  public static func endpoints(
    _ rows: [String: Provider],
    clis: [String: CLI] = [:],
  ) -> Configuration {
    Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      providers: rows,
      clis: clis,
    )
  }

  public static func endpoint(
    host: String,
    path: String? = "/models",
    credential: CredentialReference? = nil,
  ) -> Provider {
    Provider(
      kind: .openAICompatible,
      baseURL: "https://" + host + "/v1",
      modelsPath: path,
      credential: credential,
    )
  }
}

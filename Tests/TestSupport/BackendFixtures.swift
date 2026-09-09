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
    programs: any BackendProgramRunning = FakeBackendProgram(),
    http: any CatalogueHTTP = FakeCatalogueHTTP(),
    files: any ProofFiles = FakeProofFiles(),
    credentials: any Credentials = EnvironmentCredentials([:]),
  )
    -> any BackendServing
  {
    backendServices(programs: programs, http: http, files: files, credentials: credentials)
  }
}

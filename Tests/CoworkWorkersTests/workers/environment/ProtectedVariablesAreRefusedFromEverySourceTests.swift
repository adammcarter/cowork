import CoworkConfig
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.environment.protected-variables-are-refused-from-every-source")
struct ProtectedVariablesAreRefusedFromEverySourceTests {
  // @use-case:workers.environment.protected-variables-are-refused-from-every-source#unit-tests.every-protected-destination-is-refused-however-it-arrives
  @Test(arguments: Array(ProtectedVariables.exact).sorted() + ["DYLD_ANYTHING", "LD_ANYTHING"])
  func `every protected destination is refused however it arrives`(name: String) {
    for source in 0 ... 2 {
      var row = LaunchStage.minimalRow()
      row.providers = ["p"]
      var provider = Provider(kind: .anthropic, baseURL: "https://example.com")
      if source == 0 {
        row.environment = [name: "unsafe"]
      }
      if source == 1 {
        row.credential = CredentialReference(variable: name)
      }
      if source == 2 {
        provider = Provider(
          kind: .anthropic,
          baseURL: "https://example.com",
          credential: CredentialReference(variable: name),
        )
      }
      let builder: any EnvironmentBuilding = EnvironmentBuilder(
        credentials: EnvironmentCredentials([name: "unsafe"]),
      )
      let fault = #expect(throws: EnvironmentRefusal.self) {
        try builder.build(
          for: row,
          providers: ["p": provider],
          fronting: "p",
          values: TokenValues(),
        )
      }
      #expect(String(describing: fault).contains(name))
    }
  }

  // @use-case:end workers.environment.protected-variables-are-refused-from-every-source#unit-tests.every-protected-destination-is-refused-however-it-arrives

  // @use-case:workers.environment.protected-variables-are-refused-from-every-source#unit-tests.ordinary-entries-preserve-the-safe-base-and-credential-precedence
  @Test func `ordinary entries preserve the safe base and credential precedence`() throws {
    var row = LaunchStage.minimalRow()
    row.environment = ["QUIET": "1", "C_TOKEN": "from-row"]
    row.credential = CredentialReference(variable: "C_TOKEN")
    let builder = EnvironmentBuilder(credentials: EnvironmentCredentials(["C_TOKEN": "resolved"]))
    let result = try builder.build(for: row, providers: [:], fronting: nil, values: TokenValues())
    #expect(result["PATH"] == WorkerEnvironment.base["PATH"])
    #expect(result["QUIET"] == "1")
    #expect(result["C_TOKEN"] == "resolved")
  }
  // @use-case:end workers.environment.protected-variables-are-refused-from-every-source#unit-tests.ordinary-entries-preserve-the-safe-base-and-credential-precedence
}

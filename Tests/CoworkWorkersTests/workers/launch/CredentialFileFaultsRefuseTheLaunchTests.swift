import CoworkConfig
import CoworkRecords
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.credential-file-faults-refuse-the-launch")
struct CredentialFileFaultsRefuseTheLaunchTests {
  // @use-case:workers.launch.credential-file-faults-refuse-the-launch#unit-tests.a-named-file-fault-refuses-launch-even-with-a-shell-fallback
  @Test(arguments: [false, true], [false, true])
  func `a named file fault refuses launch even with a shell fallback`(
    malformed: Bool,
    fronted: Bool,
  ) async throws {
    let fixture = try CredentialFileStage()
    let file = try fixture.env(
      malformed ? "not an assignment\n" : "KEY=from-file\n",
      mode: malformed ? 0o600 : 0o644,
    )
    for shell in [["KEY": "from-shell"], [:]] {
      var row = LaunchStage.minimalRow()
      row.providers = ["p"]
      if !fronted {
        row.credential = fixture.reference("KEY")
      }
      let providers: [String: any ProviderDescribing] = ["p": Provider(
        kind: .anthropic,
        baseURL: "https://example.com",
        credential: fronted ? fixture.reference("KEY") : nil,
      )]
      let stage = LaunchStage(
        row: row,
        providers: providers,
        credentials: ResolvedCredentials(file: file, environment: shell),
      )
      do {
        let run = try await stage.launch(stage.request(provider: fronted ? "p" : nil))
        _ = try? await run.settled()
        Issue.record("credential file fault did not refuse launch")
      } catch {
        let description = String(describing: error)
        #expect(description.contains(malformed ? "malformed" : "untrusted"))
        #expect(description.contains(fixture.envPath))
        #expect(!description.contains("from-shell"))
      }
      #expect(await stage.spawner.specs.isEmpty)
      #expect(await stage.records.read(stage.id)?.ending?.state == .failed)
    }
  }
  // @use-case:end workers.launch.credential-file-faults-refuse-the-launch#unit-tests.a-named-file-fault-refuses-launch-even-with-a-shell-fallback
}

import CoworkConfig
import CoworkRecords
import Testing
import TestSupport
@testable import CoworkBackends
@testable import CoworkWorkers

@Suite("backends.routing.a-name-nothing-configures-is-refused-as-unknown")
struct ANameNothingConfiguresIsRefusedAsUnknownTests {
  // @use-case:backends.routing.a-name-nothing-configures-is-refused-as-unknown#unit-tests.a-name-matching-no-row-is-unknown
  @Test(arguments: [
    ("nonesuch/model-x", nil),
    ("nonesuch", nil),
    ("nonesuch", "model-x"),
  ] as [(String, String?)])
  func `a name matching no row is refused as unknown before any launcher`(
    row: String,
    model: String?,
  ) async {
    let launchers = Self.launchers()

    let refusal = await Self.refusal(
      launching: row,
      model: model,
      in: Self.configuration,
      through: launchers,
    )

    #expect(refusal == .invalidChoice("backend.unknown"))
    #expect(await launchers.cli.requests.isEmpty)
    #expect(await launchers.provider.requests.isEmpty)
  }

  // @use-case:end backends.routing.a-name-nothing-configures-is-refused-as-unknown#unit-tests.a-name-matching-no-row-is-unknown

  // @use-case:backends.routing.a-name-nothing-configures-is-refused-as-unknown#unit-tests.a-hidden-row-reads-as-unknown
  @Test
  func `a row the project hides is refused exactly as a name nothing configures`() async throws {
    let launchers = Self.launchers()
    let selected = try Self.selected()

    let hidden = await Self.refusal(launching: "hidden", in: selected, through: launchers)
    let absent = await Self.refusal(launching: "nonesuch", in: selected, through: launchers)

    #expect(hidden == .invalidChoice("backend.unknown"))
    #expect(hidden == absent)
    #expect(await launchers.cli.requests.isEmpty)
  }

  // @use-case:end backends.routing.a-name-nothing-configures-is-refused-as-unknown#unit-tests.a-hidden-row-reads-as-unknown

  // @use-case:backends.routing.a-name-nothing-configures-is-refused-as-unknown#unit-tests.a-visible-row-refused-by-its-grant-is-unavailable
  @Test
  func `a visible row with a model its grant refuses is unavailable, not unknown`() async throws {
    let launchers = Self.launchers()
    let selected = try Self.selected()

    let refusal = await Self.refusal(
      launching: "visible",
      model: "denied",
      in: selected,
      through: launchers,
    )

    #expect(refusal == .invalidChoice("backend.unavailable"))
    #expect(await launchers.cli.requests.isEmpty)
  }
  // @use-case:end backends.routing.a-name-nothing-configures-is-refused-as-unknown#unit-tests.a-visible-row-refused-by-its-grant-is-unavailable
}

// MARK: - Helpers

private extension ANameNothingConfiguresIsRefusedAsUnknownTests {
  struct Launchers {
    let cli: MockControlledLaunchers
    let provider: MockControlledLaunchers
  }

  static let configuration = Configuration(
    schemaVersion: 1,
    general: General(attachment: .attached),
    providers: ["p": Provider(kind: .openAICompatible, baseURL: "https://example.invalid")],
    clis: ["visible": BackendFixtures.cli(), "hidden": BackendFixtures.cli()],
    profiles: ["safe": Profile(cliModels: ["visible": ["allowed"]])],
  )

  static func selected() throws -> any ConfigurationDescribing {
    try ProjectSelection().apply(["profiles": .array([.string("safe")])], to: configuration)
  }

  static func launchers() -> Launchers {
    Launchers(
      cli: MockControlledLaunchers(records: MemoryRecordStore()),
      provider: MockControlledLaunchers(records: MemoryRecordStore()),
    )
  }

  static func refusal(
    launching row: String,
    model: String? = nil,
    in configuration: any ConfigurationDescribing,
    through launchers: Launchers,
  ) async -> LaunchRefusal? {
    let launcher = routedLauncher(
      configuration: configuration,
      cli: launchers.cli,
      provider: launchers.provider,
    )
    let request = LaunchRequest(
      id: DaemonStage.id(610),
      intent: "unknown backend",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "Reply OK.", model: model),
    )
    do {
      let handle = try await launcher.launch(request, as: row)
      await handle.cancel()
      return nil
    } catch {
      return error
    }
  }
}

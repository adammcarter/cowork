//: @use-case:backends.allowed_models.catalogues_offer_only_admitted_models
import CoworkBackends
import CoworkConfig
import CoworkDaemon
import Testing
import TestSupport

@Suite("backends.allowed_models.catalogues_offer_only_admitted_models")
struct CataloguesOfferOnlyAdmittedModelsTests {
  @Test
  func `a limited sibling leaves an unrestricted printed catalogue unchanged`() async throws {
    let limited = try AllowedModelsFixture.configuration()
    let configuration = try Configuration(
      schemaVersion: 1,
      general: limited.general,
      clis: ["claude": #require(limited.clis["claude"]), "other": BackendFixtures.cli()],
    )
    let transcript = String(repeating: "printed help ", count: 400)
    let runner = MockBackendProgram { _ in
      BackendFixtures.reply(transcript)
    }
    let rows = try await BackendFixtures.service(programs: runner).models(
      configuration,
      backend: "other",
    )
    #expect(rows.first?.transcript == [transcript])
  }

  @Test(arguments: ["claude", nil] as [String?])
  func `a row without a recipe lists its declared choices without running a program`(
    _ backend: String?,
  ) async throws {
    let configuration = try AllowedModelsFixture.configuration()
    let runner = MockBackendProgram()
    let rows = try await BackendFixtures.service(programs: runner).models(
      configuration,
      backend: backend,
    )
    #expect(rows.first?.models.map(\.id) == AllowedModelsFixture.allowed)
    #expect(rows.first?.fault == nil)
    #expect(await runner.specs.isEmpty)
  }

  @Test(arguments: [AllowedModelsFixture.opus, AllowedModelsFixture.sonnet])
  func `structured discovery preserves metadata and filters defaults`(_ defaultModel: String)
    async throws
  {
    let configuration = try AllowedModelsFixture.configuration(extra: """
    [cli.claude.models]
    source = "stdio_jsonrpc_model_list"
    args = ["--models"]
    """)
    let runner = MockBackendProgram { _ in
      BackendFixtures.reply("""
      {"id":1,"result":{"data":[
        {"id":"\(AllowedModelsFixture.sonnet)","isDefault":\(defaultModel == AllowedModelsFixture
        .sonnet),
         "supportedReasoningEfforts":[{"reasoningEffort":"high"}],"defaultReasoningEffort":"high"},
        {"id":"\(AllowedModelsFixture.opus)","isDefault":\(defaultModel == AllowedModelsFixture
        .opus)}
      ]}}
      """)
    }
    let rows = try await BackendFixtures.service(programs: runner).models(
      configuration,
      backend: "claude",
    )
    #expect(rows.first?.models.map(\.id) == [AllowedModelsFixture.sonnet])
    #expect(rows.first?.models.first?.efforts == ["high"])
    #expect(rows.first?.models.first?.defaultEffort == "high")
    #expect(rows.first?
      .defaultModel == (defaultModel == AllowedModelsFixture.opus ? nil : defaultModel))
  }

  @Test(arguments: [true, false])
  func `printed catalogues respect an optional limit`(_ limited: Bool) async throws {
    let configuration = try AllowedModelsFixture.configuration(
      list: limited ? #"["claude-sonnet-5-5", "claude-haiku-4-5-20251001"]"# : nil,
      extra: """
      [cli.claude.models]
      source = "command_output"
      args = ["--models"]
      """,
    )
    let runner = MockBackendProgram { _ in
      BackendFixtures.reply(AllowedModelsFixture.sonnet + "\n" + AllowedModelsFixture.opus + "\n")
    }
    let rows = try await BackendFixtures.service(programs: runner).models(
      configuration,
      backend: "claude",
    )
    #expect(rows.first?.transcript == (limited
        ? [AllowedModelsFixture.sonnet]
        : [AllowedModelsFixture.sonnet, AllowedModelsFixture.opus]))
  }

  @Test(arguments: [true, false])
  func `profile catalogues use the intersection including an empty intersection`(
    _ includesAllowed: Bool,
  ) async throws {
    let configuration = try AllowedModelsFixture.configuration(extra: """
    [profile.selected.cli_models]
    claude = ["claude-opus-5-5"\(includesAllowed ? ", \"claude-haiku-4-5-20251001\"" : "")]
    """)
    let selected = try ProjectSelection().apply(
      ["profiles": .array([.string("selected")])],
      to: configuration,
    )
    let rows = try await BackendFixtures.service().models(selected, backend: "claude")
    #expect(rows.first?.models.map(\.id) == (includesAllowed ? [AllowedModelsFixture.haiku] : []))
  }

  @Test
  func `backend descriptions advertise required models and available catalogues`() async throws {
    let configuration = try AllowedModelsFixture.configuration()
    let stage = try DaemonStage(afterwards: .loads(configuration))
    let running = stage.start()
    let connection = await stage.attach(stage.hello())
    await connection.ask(.backends(request: "models", backend: "claude"))
    let answer = await connection.answer(for: "models")
    if case let .backends(listing) = answer?.result {
      #expect(listing.rows.first?.model == "required")
      #expect(listing.rows.first?.modelListing == true)
    } else {
      Issue.record("No backend description")
    }
    await connection.hangUp()
    _ = await stage.stop(running)
  }
}

//: @use-case:end backends.allowed_models.catalogues_offer_only_admitted_models

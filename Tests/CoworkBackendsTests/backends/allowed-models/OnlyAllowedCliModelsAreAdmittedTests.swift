import CoworkBackends
import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

@Suite("backends.allowed-models.only-allowed-cli-models-are-admitted")
struct OnlyAllowedCliModelsAreAdmittedTests {
  // @use-case:backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.the-daemon-preserves-the-model-refusal-on-resume
  @Test
  func `the daemon preserves the model refusal on resume`() async throws {
    let configuration = try AllowedModelsFixture.configuration()
    let unrestricted = try AllowedModelsFixture.configuration(list: nil)
    let stage = try DaemonStage(afterwards: .loads(configuration))
    var previous = try Self.request(model: AllowedModelsFixture.opus).updating {
      $0.id = WaitStage.mint(seed: 1)
    }.admittedRecord(backend: "claude", configuration: unrestricted)
    previous.continuation = "existing-session"
    previous.ending = Ending(state: .succeeded, at: Date())
    try await stage.records.create(previous)
    let running = stage.start()
    let connection = await stage.attach(stage.hello())
    await connection.ask(.followUp(
      request: "resume",
      predecessor: previous.id,
      launch: Self.request(model: nil),
    ))
    let answer = await connection.answer(for: "resume")
    if case let .failed(said)? = answer?.result {
      #expect(said.word == .refused("backend.model_not_allowed"), "\(said)")
      let reported = await stage.failures.lines.joined(separator: "\n")
      for expected in ["claude", AllowedModelsFixture.opus] + AllowedModelsFixture.allowed {
        #expect(reported.contains(expected))
      }
    } else {
      Issue.record("Resume lost its admission diagnostic: \(String(describing: answer?.result))")
    }
    #expect(await stage.spawner.handles.isEmpty)
    await connection.hangUp()
    _ = await stage.stop(running)
  }

  // @use-case:end backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.the-daemon-preserves-the-model-refusal-on-resume

  // @use-case:backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.listed-models-reach-the-launcher-unchanged
  @Test(arguments: AllowedModelsFixture.allowed)
  func `listed models reach the launcher unchanged`(_ model: String) async throws {
    let configuration = try AllowedModelsFixture.configuration()
    let cli = MockControlledLaunchers(records: MemoryRecordStore())
    let launcher = routedLauncher(configuration: configuration, cli: cli, provider: cli)
    let handle = try await launcher.launch(Self.request(model: model), as: "claude")
    #expect(await cli.requests.first?.invocation.model == model)
    await handle.cancel()
  }

  // @use-case:end backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.listed-models-reach-the-launcher-unchanged

  // @use-case:backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.unlisted-and-missing-models-never-start-a-process
  @Test(arguments: [AllowedModelsFixture.opus, "other", nil] as [String?])
  func `unlisted and missing models never start a process`(_ model: String?) async throws {
    let configuration = try AllowedModelsFixture.configuration()
    let cli = MockControlledLaunchers(records: MemoryRecordStore())
    let launcher = routedLauncher(configuration: configuration, cli: cli, provider: cli)
    do {
      let handle = try await launcher.launch(Self.request(model: model), as: "claude")
      await handle.cancel()
      Issue.record("A model outside the list was launched")
    } catch let LaunchRefusal.choice(.route(failure)) {
      let reason = failure.message
      #expect(reason.contains("claude"))
      #expect(reason.contains(model ?? "required"))
      for allowed in AllowedModelsFixture.allowed {
        #expect(reason.contains(allowed))
      }
    }
    #expect(await cli.requests.isEmpty)
    let route = BackendRoute(row: "claude", model: model, provider: nil, endpoint: false)
    #expect(!configuration.admits(route))
  }

  // @use-case:end backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.unlisted-and-missing-models-never-start-a-process

  // @use-case:backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.profiles-narrow-but-cannot-widen-the-global-list
  @Test
  func `profiles narrow but cannot widen the global list`() throws {
    let configuration = try AllowedModelsFixture.configuration(extra: """
    [profile.narrow.cli_models]
    claude = ["claude-haiku-4-5-20251001", "claude-opus-5-5"]
    [profile.wide.cli_models]
    claude = ["claude-opus-5-5"]
    """)
    let selected = try ProjectSelection().apply(
      ["profiles": .array([.string("narrow"), .string("wide")])],
      to: configuration,
    )
    let resolver = RouteResolver()
    #expect(try resolver.resolve("claude/" + AllowedModelsFixture.haiku, in: selected)
      .model == AllowedModelsFixture.haiku)
    for model in [AllowedModelsFixture.sonnet, AllowedModelsFixture.opus] {
      #expect(throws: (any Error).self) {
        try resolver.resolve("claude/" + model, in: selected)
      }
      #expect(!selected.admits(BackendRoute(
        row: "claude", model: model, provider: nil, endpoint: false,
      )))
    }
  }

  // @use-case:end backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.profiles-narrow-but-cannot-widen-the-global-list

  // @use-case:backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.a-resumed-dispatch-uses-the-same-admission-rule
  @Test(arguments: [AllowedModelsFixture.sonnet, AllowedModelsFixture.opus, nil] as [String?])
  func `a resumed dispatch uses the same admission rule`(_ model: String?) async throws {
    let configuration = try AllowedModelsFixture.configuration()
    let unrestricted = try AllowedModelsFixture.configuration(list: nil)
    let records = MemoryRecordStore()
    var previous = try Self.request(model: model).updating {
      $0.id = WaitStage.mint(seed: 1)
    }.admittedRecord(
      backend: "claude",
      configuration: unrestricted,
    )
    previous.continuation = "existing-session"
    previous.ending = Ending(state: .succeeded, at: Date())
    try await records.create(previous)
    let followUp = try await records.followUp(
      previous.id,
      request: Self.request(model: nil),
      configuration: configuration,
    )
    #expect(followUp.request.invocation.resume == "existing-session")
    #expect(followUp.request.invocation.model == model)
    let cli = MockControlledLaunchers(records: records)
    let launcher = routedLauncher(configuration: configuration, cli: cli, provider: cli)
    do {
      let handle = try await launcher.launch(followUp.request, as: followUp.row)
      await handle.cancel()
      #expect(model == AllowedModelsFixture.sonnet)
    } catch let LaunchRefusal.choice(.route(failure)) {
      let reason = failure.message
      #expect(model != AllowedModelsFixture.sonnet)
      #expect(reason.contains(model ?? "required"))
      #expect(reason.contains(AllowedModelsFixture.sonnet))
    }
    #expect(await cli.requests.count == (model == AllowedModelsFixture.sonnet ? 1 : 0))
  }

  // @use-case:end backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.a-resumed-dispatch-uses-the-same-admission-rule

  // @use-case:backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.fronted-model-suffixes-are-exact-and-endpoints-stay-unrestricted
  @Test
  func `fronted model suffixes are exact and endpoints stay unrestricted`() throws {
    let configuration = try AllowedModelsFixture.configuration(
      list: #"["p/東京/model"]"#,
      extra: """
      providers = ["p"]
      [provider.p]
      kind = "openai_compatible"
      base_url = "https://example.invalid"
      """,
    )
    let resolver = RouteResolver()
    #expect(try resolver.resolve("claude/p/東京/model", in: configuration).model == "p/東京/model")
    #expect(try resolver.resolve("p/anything", in: configuration).endpoint)
    #expect(throws: (any Error).self) {
      try resolver.resolve("claude/p/other", in: configuration)
    }
  }
  // @use-case:end backends.allowed-models.only-allowed-cli-models-are-admitted#unit-tests.fronted-model-suffixes-are-exact-and-endpoints-stay-unrestricted
}

private extension OnlyAllowedCliModelsAreAdmittedTests {
  static func request(model: String?) -> LaunchRequest {
    LaunchRequest(
      id: WaitStage.mint(seed: 2),
      intent: "model limit",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "work", model: model),
    )
  }
}

import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.admission.a-different-configuration-is-refused-by-name")
struct ADifferentConfigurationIsRefusedByNameTests {
  // @use-case:daemon.admission.a-different-configuration-is-refused-by-name#unit-tests.a-foreign-configuration-is-refused-before-launcher-or-retirement
  @Test(arguments: [DaemonStage.build, "forged-new-build"])
  func `a foreign configuration is refused before launcher or retirement`(
    _ build: String,
  ) async throws {
    let stage = try DaemonStage()
    let task = stage.start()
    let foreign = "/configuration/another user's 配置.toml"
    let hello = SessionHello(
      processID: 900,
      workingDirectory: "/work",
      environment: ["COWORK_SESSION": "foreign"],
      recordsPath: DaemonStage.recordsPath,
      configurationPath: foreign,
      build: build,
      executablePath: DaemonStage.ownPath,
    )
    let session = await stage.attach(hello)
    #expect(await eventually { await session.greeting != nil })
    if case let .refused(message, status) = await session.greeting {
      #expect(message.contains(foreign))
      #expect(message.contains(stage.configurationPath))
      #expect(status == 78)
    } else {
      Issue.record("a different configuration must be refused by name")
    }
    #expect(await stage.daemon.attachments.said(by: "foreign") == nil)
    #expect(await stage.daemon.attachments.retiring == nil)
    let matching = await stage.attach(stage.hello())
    #expect(await eventually { await matching.greeting != nil })
    #expect(await matching.greeting == .serving(notes: [], resuming: []))
    await stage.stop(task)
  }
  // @use-case:end daemon.admission.a-different-configuration-is-refused-by-name#unit-tests.a-foreign-configuration-is-refused-before-launcher-or-retirement
}

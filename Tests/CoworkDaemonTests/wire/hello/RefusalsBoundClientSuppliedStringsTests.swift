import CoworkContract
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("wire.hello.refusals-bound-client-supplied-strings", .timeLimit(.minutes(1)))
struct RefusalsBoundClientSuppliedStringsTests {
  // @use-case:wire.hello.refusals-bound-client-supplied-strings#unit-tests.hello-refusals-cap-every-claimed-path-in-utf8-bytes
  @Test(arguments: ["configuration", "records", "executable"], ["Z", "😀", "\u{0301}"])
  func `hello refusals cap every claimed path in UTF8 bytes`(
    field: String,
    scalar: String,
  ) async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let input = String(repeating: scalar, count: 4096)
    let hello = SessionHello(
      processID: 900,
      workingDirectory: "/work",
      environment: [:],
      recordsPath: field == "records" ? input : DaemonStage.recordsPath,
      configurationPath: field == "configuration" ? input : stage.configurationPath,
      build: field == "executable" ? "stray" : DaemonStage.build,
      executablePath: field == "executable" ? input : DaemonStage.ownPath,
    )
    let session = await stage.attach(hello)
    await session.greeted()
    if case let .refused(message, status) = await session.greeting {
      let echoed = message.unicodeScalars.filter { String($0) == scalar }.count * scalar.utf8.count
      let truncated = message.contains("[truncated]")
      #expect(echoed <= 256 - "…[truncated]".utf8.count)
      #expect(truncated)
      #expect(status == 78)
    } else {
      Issue.record("expected a pre-admission refusal")
    }
    await stage.stop(running)
  }
  // @use-case:end wire.hello.refusals-bound-client-supplied-strings#unit-tests.hello-refusals-cap-every-claimed-path-in-utf8-bytes
}

import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkWorkers
import Testing
import TestSupport

@Suite("tools.start.standing-prose-is-refused-empty-or-oversized")
struct StandingProseIsRefusedEmptyOrOversizedTests {
  // @use-case:tools.start.standing-prose-is-refused-empty-or-oversized#unit-tests.prose-that-instructs-nothing-is-refused-by-name-and-nothing-starts
  @Test(arguments: ["", " ", "\n\t ", "\u{0}"])
  func `prose that instructs nothing is refused by name, and nothing starts`(
    prose: String,
  ) async {
    let daemon = MemoryToolDaemon()
    let result = await Self.start(daemon, standing: prose)
    #expect(result.value["isError"] == true)
    #expect(Self.text(result).contains("standing.empty"))
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.start.standing-prose-is-refused-empty-or-oversized#unit-tests.prose-that-instructs-nothing-is-refused-by-name-and-nothing-starts

  // @use-case:tools.start.standing-prose-is-refused-empty-or-oversized#unit-tests.one-byte-over-the-ceiling-is-refused-by-name-with-the-ceiling
  @Test func `one byte over the ceiling is refused by name, with the ceiling`() async {
    let daemon = MemoryToolDaemon()
    let result = await Self.start(daemon, standing: String(repeating: "a", count: 65537))
    #expect(result.value["isError"] == true)
    #expect(Self.text(result).contains("standing.too-large"))
    #expect(Self.text(result).contains("65536"))
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.start.standing-prose-is-refused-empty-or-oversized#unit-tests.one-byte-over-the-ceiling-is-refused-by-name-with-the-ceiling

  // @use-case:tools.start.standing-prose-is-refused-empty-or-oversized#unit-tests.exactly-the-ceiling-is-delivered-whole
  @Test func `exactly the ceiling is delivered whole`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.started(ToolsRig.record.id))
    let prose = String(repeating: "a", count: 65536)
    #expect(await Self.start(daemon, standing: prose).value["isError"] == false)
    let launch = try #require(await Self.launch(daemon))
    #expect(launch.standingText == prose)
    #expect(launch.standingText?.utf8.count == 65536)
  }

  // @use-case:end tools.start.standing-prose-is-refused-empty-or-oversized#unit-tests.exactly-the-ceiling-is-delivered-whole

  // @use-case:tools.start.standing-prose-is-refused-empty-or-oversized#unit-tests.the-bound-is-counted-in-bytes-not-in-characters
  @Test func `the bound is counted in bytes, not in characters`() async throws {
    // 32768 two-byte scalars is exactly the ceiling, and far under it counted
    // in characters — so a build counting characters accepts what follows.
    let atCeiling = String(repeating: "é", count: 32768)
    #expect(atCeiling.utf8.count == 65536)
    let accepting = MemoryToolDaemon()
    await accepting.setResult(.started(ToolsRig.record.id))
    #expect(await Self.start(accepting, standing: atCeiling).value["isError"] == false)
    let launch = try #require(await Self.launch(accepting))
    #expect(launch.standingText == atCeiling)

    let refusing = MemoryToolDaemon()
    let over = await Self.start(refusing, standing: atCeiling + "é")
    #expect(over.value["isError"] == true)
    #expect(Self.text(over).contains("standing.too-large"))
    #expect(await refusing.recordedAsks.isEmpty)
  }
  // @use-case:end tools.start.standing-prose-is-refused-empty-or-oversized#unit-tests.the-bound-is-counted-in-bytes-not-in-characters
}

private extension StandingProseIsRefusedEmptyOrOversizedTests {
  static func start(_ daemon: MemoryToolDaemon, standing: String) async -> ToolResult {
    guard let tool = writeTools(daemon: daemon, session: "owner")
      .first(where: { $0.name == "dispatch_start" })
    else { return ToolResult(failure: "fault", message: "dispatch_start is not served") }
    return await tool.call(arguments: [
      "backend": "cli",
      "task": "work",
      "intent": "prove standing",
      "workspace": .null,
      "standing": .string(standing),
    ])
  }

  static func launch(_ daemon: MemoryToolDaemon) async -> LaunchRequest? {
    guard case let .startCorrelated(_, launch, _) = await daemon.recordedAsks.first
    else { return nil }
    return launch
  }

  static func text(_ result: ToolResult) -> String {
    result.value["content"].array?.compactMap { $0["text"].string }.joined() ?? ""
  }
}

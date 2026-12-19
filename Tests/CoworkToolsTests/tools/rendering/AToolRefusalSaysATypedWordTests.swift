import CoworkFailures
import CoworkToolKit
import CoworkTools
import Testing
import TestSupport

@Suite("tools.rendering.a-tool-refusal-says-a-typed-word")
struct AToolRefusalSaysATypedWordTests {
  // @use-case:tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.a-start-refusal-says-its-word-exactly
  @Test(arguments: [
    (
      JSON.object(["workspace": "null"]),
      "refused: workspace.unsupported: workspace is an absolute path, "
        + "or the word provisioned or none",
    ),
    (
      JSON.object(["workspace": "none", "standing": " "]),
      "refused: standing.empty: standing must be text that instructs something, without a NUL",
    ),
    (
      JSON.object([
        "workspace": "none",
        "standing": JSON.string(String(repeating: "a", count: 65537)),
      ]),
      "refused: standing.too-large: standing takes at most 65536 UTF-8 bytes; this is 65537",
    ),
  ])
  func `a start refusal says its word and its sentence exactly as before`(
    extra: JSON,
    expected: String,
  ) async {
    let daemon = MemoryToolDaemon()

    let result = await Self.start(daemon, extra: extra)

    #expect(result.value["isError"] == true)
    #expect(result.value["content"][0]["text"] == .string(expected))
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.a-start-refusal-says-its-word-exactly

  // @use-case:tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.a-read-refusal-says-its-word-exactly
  @Test(arguments: [
    (
      "dispatch_status",
      JSON.object(["id": "not a dispatch id"]),
      "refused: dispatch.invalid_id: id must be a dispatch identifier",
    ),
    (
      "dispatch_tags",
      JSON.object(["scope": "global", "cursor": "never-issued"]),
      "refused: cursor.invalid: expired, foreign, malformed or changed query",
    ),
    (
      "dispatch_output",
      JSON.object(["id": JSON.string(ToolsRig.id), "source": "stdout", "cursor": "never-issued"]),
      "refused: cursor.invalid",
    ),
  ])
  func `a read refusal opens with its word and its sentence exactly as before`(
    tool: String,
    arguments: JSON,
    expected: String,
  ) async {
    let daemon = MemoryToolDaemon()

    let result = await Self.call(tool, daemon: daemon, arguments: arguments)

    #expect(result.value["isError"] == true)
    let text = result.value["content"][0]["text"].string ?? ""
    #expect(text.split(separator: "\n").first.map(String.init) == expected)
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.a-read-refusal-says-its-word-exactly

  // @use-case:tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.the-tool-words-are-in-the-vocabulary
  @Test
  func `the tools' refusal words are catalogued and listed with every other word`() throws {
    let listed = try #require(ExpectedFailureWords.all["ToolRefusal"])

    #expect(FailureCatalogue.all.contains { $0.typeName == "ToolRefusal" })
    #expect(Set(listed.values.map(\.word)) == [
      "workspace.unsupported",
      "standing.empty",
      "standing.too-large",
      "dispatch.invalid_id",
      "cursor.invalid",
    ])
    #expect(listed.values.allSatisfy { $0.kind == .refused })
    #expect(!ExpectedFailureWords.all.values.contains { cases in
      cases.values.contains { $0.word == "choice.unsupported" }
    })
  }
  // @use-case:end tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.the-tool-words-are-in-the-vocabulary
}

private extension AToolRefusalSaysATypedWordTests {
  static func call(_ name: String, daemon: MemoryToolDaemon, arguments: JSON) async -> ToolResult {
    let served = readTools(daemon: daemon, session: "owner") + writeTools(
      daemon: daemon,
      session: "owner",
    )
    return await served.first { $0.name == name }?.call(arguments: arguments)
      ?? ToolResult(refusal: "not served")
  }

  static func start(_ daemon: MemoryToolDaemon, extra: JSON) async -> ToolResult {
    var fields: [String: JSON] = ["backend": "cli", "task": "Work", "intent": "Be refused"]
    fields.merge(extra.object ?? [:]) { _, given in given }
    let tool = writeTools(daemon: daemon, session: "owner").first { $0.name == "dispatch_start" }
    return await tool?.call(arguments: .object(fields))
      ?? ToolResult(refusal: "no dispatch_start")
  }
}

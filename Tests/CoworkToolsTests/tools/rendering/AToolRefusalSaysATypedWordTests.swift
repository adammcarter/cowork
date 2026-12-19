import CoworkDaemon
import CoworkFailures
import CoworkFiles
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import Testing
import TestSupport
@testable import CoworkTools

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

  // @use-case:tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.the-other-worded-answers-keep-their-text
  @Test
  func `every answer that once said its word as text says the same text now`(
  )
    async throws
  {
    let changed = try await Self.changedBackend()
    let oversized = ToolResult(fields: .object(Dictionary(uniqueKeysWithValues: (0 ..< 40000).map {
      ("k\($0)", JSON.string(String(repeating: "a", count: 200)))
    })))
    var note = SampleSubjects.note
    note.progress = .cancelled
    let cancelled = try await TaskAnswer.answer(note, daemon: MemoryToolDaemon())
    let changedQuery = ToolFailure(owner: CursorRefusal.invalid("query changed"), "query changed")
      .result

    #expect(Self.text(changed) == "refused: conversation.backend_changed: the backend row moved "
      + "since the predecessor ran.\nfields:\n  executable  /bin/c → /changed\npredecessor: "
      + ToolsRig.id + "\npredecessor_fingerprint: cw-fp-old\ncurrent_fingerprint: cw-fp-new\n"
      + "send acknowledge_changed_backend with exactly those three values to continue anyway.")
    #expect(Self.text(oversized) == "fault: answer.too_large")
    #expect(cancelled.map(Self.text) == "refused: task.cancelled")
    #expect(Self.text(changedQuery) == "refused: cursor.invalid: query changed")
  }

  // @use-case:end tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.the-other-worded-answers-keep-their-text

  // @use-case:tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.every-refusal-opens-with-a-word
  @Test(arguments: [
    (
      "dispatch_list",
      JSON.object([:]),
      "refused: argument.missing: Missing required argument: scope",
    ),
    (
      "dispatch_list",
      JSON.object(["scope": "global", "stray": 1]),
      "refused: argument.undeclared: Undeclared argument: stray",
    ),
    (
      "dispatch_list",
      JSON.object(["scope": "global", "max_rows": 0]),
      "refused: list.invalid_limit: max_rows must be an integer of at least 1",
    ),
    (
      "dispatch_list",
      JSON.object(["scope": "global", "state": "asleep"]),
      "refused: filter.state_unknown: Unknown state: asleep",
    ),
    (
      "dispatch_list",
      JSON.object(["scope": "global", "workspace": "provisioned"]),
      "refused: filter.workspace_not_stored: workspace filters recorded absolute workspace paths; "
        + "provisioned is a dispatch selection, not a stored path",
    ),
    (
      "dispatch_start",
      JSON.object([
        "backend": "cli", "task": "Work", "intent": "Be refused", "workspace": "none",
        "interactive": "yes",
      ]),
      "refused: interactive.not_boolean: interactive must be boolean",
    ),
    (
      "dispatch_output",
      JSON.object(["id": JSON.string(ToolsRig.id), "source": "stdout", "max_bytes": 0]),
      "refused: output.max_bytes_invalid: max_bytes must be 1 through 1048576",
    ),
    (
      "dispatch_output",
      JSON.object([
        "id": JSON.string(ToolsRig.id), "source": "stdout", "from": "end", "cursor": "any",
      ]),
      "refused: output.end_with_cursor: from: end reads the end itself; send it without a cursor",
    ),
  ])
  func `a refusal about the caller's arguments opens with its word, then the sentence it said`(
    tool: String,
    arguments: JSON,
    expected: String,
  ) async {
    let daemon = MemoryToolDaemon()

    let result = await Self.call(tool, daemon: daemon, arguments: arguments)

    #expect(result.value["isError"] == true)
    #expect(result.value["content"][0]["text"] == .string(expected))
    #expect(await daemon.recordedAsks.isEmpty)
  }

  // @use-case:end tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.every-refusal-opens-with-a-word

  // @use-case:tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.one-owner-per-word
  @Test
  func `no word the tools say is owned by another failure type as well`() throws {
    let tools = try #require(ExpectedFailureWords.all["ToolRefusal"])
    let others = ExpectedFailureWords.all.filter { $0.key != "ToolRefusal" }
      .flatMap { $0.value.values.map(\.word) }

    #expect(Set(tools.values.map(\.word)).isDisjoint(with: others))
    #expect(tools.values.allSatisfy { $0.word.contains(".") && $0.kind == .refused })
  }

  // @use-case:end tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.one-owner-per-word

  // @use-case:tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.the-tool-words-are-in-the-vocabulary
  @Test
  func `the tools' refusal words are catalogued and listed with every other word`() throws {
    let listed = try #require(ExpectedFailureWords.all["ToolRefusal"])

    #expect(FailureCatalogue.all.contains { $0.typeName == "ToolRefusal" })
    #expect(Set(listed.values.map(\.word)).isSuperset(of: [
      "workspace.unsupported",
      "standing.empty",
      "standing.too-large",
      "argument.missing",
      "argument.undeclared",
      "filter.state_unknown",
      "output.end_with_cursor",
    ]))
    #expect(!listed.values
      .contains { $0.word == "dispatch.invalid_id" || $0.word == "cursor.invalid" })
    #expect(ExpectedFailureWords.all["CursorRefusal"]?.values.map(\.word) == ["cursor.invalid"])
    #expect(listed.values.allSatisfy { $0.kind == .refused })
    #expect(!ExpectedFailureWords.all.values.contains { cases in
      cases.values.contains { $0.word == "choice.unsupported" }
    })
  }
  // @use-case:end tools.rendering.a-tool-refusal-says-a-typed-word#unit-tests.the-tool-words-are-in-the-vocabulary
}

private extension AToolRefusalSaysATypedWordTests {
  static func changedBackend() async throws -> ToolResult {
    let transition = try BackendTransition(
      predecessor: #require(DispatchID(ToolsRig.id)),
      predecessorFingerprint: "cw-fp-old",
      currentFingerprint: "cw-fp-new",
    )
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.backendChanged(transition, [
      BackendDifference(field: "executable", before: "/bin/c", after: "/changed"),
    ]))
    return await call(
      "dispatch_resume",
      daemon: daemon,
      arguments: ["id": .string(ToolsRig.id), "task": "Next", "intent": "Next"],
    )
  }

  static func text(_ result: ToolResult) -> String {
    result.value["content"][0]["text"].string ?? ""
  }

  static func call(_ name: String, daemon: MemoryToolDaemon, arguments: JSON) async -> ToolResult {
    let served = readTools(daemon: daemon, session: "owner") + writeTools(
      daemon: daemon,
      session: "owner",
    )
    return await served.first { $0.name == name }?.call(arguments: arguments)
      ?? ToolFailure(.toolUnknown, "not served").result
  }

  static func start(_ daemon: MemoryToolDaemon, extra: JSON) async -> ToolResult {
    var fields: [String: JSON] = ["backend": "cli", "task": "Work", "intent": "Be refused"]
    fields.merge(extra.object ?? [:]) { _, given in given }
    let tool = writeTools(daemon: daemon, session: "owner").first { $0.name == "dispatch_start" }
    return await tool?.call(arguments: .object(fields))
      ?? ToolFailure(.toolUnknown, "no dispatch_start").result
  }
}

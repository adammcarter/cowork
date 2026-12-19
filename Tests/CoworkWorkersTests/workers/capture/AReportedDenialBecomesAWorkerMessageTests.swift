import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The frames here are the shapes the shipped programs actually emit. The
/// claude ones were captured on 2026-09-09 from
/// `claude -p --output-format stream-json --verbose --permission-mode auto`
/// against a hook that denied Bash. Fixtures/Denials/README.md records the
/// Codex source version and the provenance of the recorded command failures.
///
/// Nothing in this suite lets an exit status stand for a denial.
@Suite("workers.capture.a-reported-denial-becomes-a-worker-message")
struct AReportedDenialBecomesAWorkerMessageTests {
  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.a-denied-tool-result-becomes-one-message-naming-the-tool-and-the-reason
  @Test func `a denied tool result becomes one message naming the tool and the reason`(
  ) async throws {
    let messages = try await Self.messages(of: Self.claudeDenial)
    #expect(messages.count == 1)
    #expect(messages.first?.kind == .denied)
    #expect(messages.first?.tool == "Bash")
    #expect(messages.first?.reason == "policy: this sandbox forbids Bash")
    #expect(messages.first?.text.contains("Bash") == true)
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.a-denied-tool-result-becomes-one-message-naming-the-tool-and-the-reason

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.the-same-denial-named-live-and-again-in-the-result-is-recorded-once
  @Test func `the same denial named live and again in the result is recorded once`() async throws {
    let messages = try await Self.messages(of: Self.claudeDenial + Self.claudeResult)
    #expect(messages.count == 1)
    #expect(messages.first?.reason == "policy: this sandbox forbids Bash")
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.the-same-denial-named-live-and-again-in-the-result-is-recorded-once

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.a-denial-only-the-closing-result-names-is-still-recorded-with-no-reason
  @Test func `a denial only the closing result names is still recorded, with no reason`(
  ) async throws {
    let messages = try await Self.messages(of: Self.claudeToolUse + Self.claudeResult)
    #expect(messages.count == 1)
    #expect(messages.first?.tool == "Bash")
    #expect(messages.first?.reason?.isEmpty == true)
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.a-denial-only-the-closing-result-names-is-still-recorded-with-no-reason

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.a-codex-command-declined-by-policy-becomes-a-denial
  @Test func `a codex command declined by policy becomes a denial`() async throws {
    let messages = try await Self.messages(of: Self.codexDenial)
    #expect(messages.count == 1)
    #expect(messages.first?.kind == .denied)
    #expect(messages.first?.tool == "echo hello")
    #expect(messages.first?.reason == "approval policy disallowed sandbox approval prompt")
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.a-codex-command-declined-by-policy-becomes-a-denial

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.a-non-zero-exit-with-nothing-reported-produces-no-denial
  @Test func `a non-zero exit with nothing reported produces no denial`() async throws {
    let messages = try await Self.messages(of: Self.claudeToolUse, ending: .exited(9))
    #expect(messages.isEmpty)
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.a-non-zero-exit-with-nothing-reported-produces-no-denial

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.an-ordinary-tool-failure-is-not-a-denial
  @Test func `an ordinary tool failure is not a denial`() async throws {
    let frame = Self.line("""
    {"type":"user","message":{"role":"user","content":[{"type":"tool_result",\
    "tool_use_id":"toolu_01K5","is_error":true,\
    "content":"npm ERR! test failed with exit code 1"}]}}
    """)
    #expect(try await Self.messages(of: Self.claudeToolUse + frame).isEmpty)
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.an-ordinary-tool-failure-is-not-a-denial

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.a-codex-item-that-failed-for-an-ordinary-reason-is-not-a-denial
  @Test func `a codex item that failed for an ordinary reason is not a denial`() async throws {
    let frame = Self.line("""
    {"type":"item.completed","item":{"id":"i9","type":"command_execution",\
    "status":"failed","command":"swift test","aggregated_output":"3 tests failed","exit_code":1}}
    """)
    #expect(try await Self.messages(of: frame).isEmpty)
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.a-codex-item-that-failed-for-an-ordinary-reason-is-not-a-denial

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.many-denials-are-all-recorded-in-the-order-the-stream-said-them
  @Test func `many denials are all recorded, in the order the stream said them`() async throws {
    var stream = Data()
    for index in 0 ..< 24 {
      stream += Self.toolUse(id: "t\(index)", name: "Tool\(index)")
      stream += Self.denied(id: "t\(index)", reason: "permission denied \(index)")
    }
    let messages = try await Self.messages(of: stream)
    #expect(messages.count == 24)
    #expect(messages.map(\.tool) == (0 ..< 24).map { "Tool\($0)" })
    #expect(messages.allSatisfy { $0.kind == .denied })
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.many-denials-are-all-recorded-in-the-order-the-stream-said-them

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.recorded-failures-stay-in-the-transcript-without-a-message-or-warning
  @Test(arguments: ["codex-command-failures", "codex-setup-errors"])
  func `recorded failures stay in the transcript without a message or warning`(
    fixture: String,
  ) async throws {
    let stream = try Self.fixture(fixture) + Self.line("""
    {"type":"item.completed","item":{"type":"agent_message","text":"done"}}
    {"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}
    """)
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    let stage = LaunchStage(row: row, script: .init(stdout: stream))

    let ending = try await stage.launch().settled()

    #expect(ending.state == .succeeded)
    #expect(ending.reason == nil)
    #expect(await stage.records.read(stage.id)?.conversation?.messages.isEmpty != false)
    #expect(await stage.output.read(.stdout, of: stage.id).bytes == stream)
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.recorded-failures-stay-in-the-transcript-without-a-message-or-warning

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.codex-approval-and-policy-refusals-retain-their-tool-and-reason
  @Test func `codex approval and policy refusals retain their tool and reason`() async throws {
    let messages = try await Self.messages(of: Self.fixture("codex-refusals"))
    #expect(messages.count == 11)
    #expect(messages.allSatisfy { $0.kind == .denied && $0.tool == "echo hello" })
    #expect(messages.first?.reason == "exec command rejected by user")
    #expect(messages.last?.reason == "`echo hello` rejected: custom rule explanation")
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.codex-approval-and-policy-refusals-retain-their-tool-and-reason

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.codex-output-cannot-turn-an-executed-or-running-command-into-a-refusal
  @Test(arguments: ["failed", "completed", "in_progress"])
  func `codex output cannot turn an executed or running command into a refusal`(
    status: String,
  ) async throws {
    let frame = Self.line("""
    {"type":"item.completed","item":{"id":"i1","type":"command_execution",\
    "status":"\(status)","command":"echo hello","exit_code":1,"aggregated_output":\
    "exec command rejected by user; permission approval sandbox \
    denied not permitted forbidden not allowed"}}
    """)
    #expect(try await Self.messages(of: frame).isEmpty)
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.codex-output-cannot-turn-an-executed-or-running-command-into-a-refusal

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.an-unrelated-codex-item-does-not-become-a-command-refusal
  @Test(
    arguments: ["mcp_tool_call", "file_change", "agent_message", "unknown"],
    ["failed", "declined"],
  )
  func `an unrelated codex item does not become a command refusal`(
    type: String,
    status: String,
  ) async throws {
    let frame = Self.line("""
    {"type":"item.completed","item":{"id":"i1","type":"\(type)",\
    "status":"\(status)","aggregated_output":"approval policy disallowed sandbox approval prompt"}}
    """)
    #expect(try await Self.messages(of: frame).isEmpty)
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.an-unrelated-codex-item-does-not-become-a-command-refusal

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.claude-error-output-and-unrelated-metadata-do-not-report-a-refusal
  @Test(arguments: ["", "permission-check", "permission-rule-extra"])
  func `claude error output and unrelated metadata do not report a refusal`(
    metadata: String,
  ) async throws {
    let frame = Self.line("""
    {"type":"user","message":{"role":"user","content":[{"type":"tool_result",\
    "tool_use_id":"toolu_01K5","is_error":true,\
    "content":"permission approval sandbox denied not permitted forbidden not allowed"}]},\
    "tool_result_meta":[{"id":"toolu_01K5","non_execution_kind":"\(metadata)"}]}
    """)
    #expect(try await Self.messages(of: Self.claudeToolUse + frame).isEmpty)
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.claude-error-output-and-unrelated-metadata-do-not-report-a-refusal

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.claude-structured-refusal-is-recognized-without-refusal-words
  @Test func `claude structured refusal is recognized without refusal words`() async throws {
    let messages = try await Self.messages(of: Self.fixture("claude-refusal"))
    #expect(messages.count == 1)
    #expect(messages.first?.tool == "Bash")
    #expect(messages.first?.reason == "This action was declined.")
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.claude-structured-refusal-is-recognized-without-refusal-words

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.claude-refusal-metadata-belongs-only-to-its-correlated-error-result
  @Test func `claude refusal metadata belongs only to its correlated error result`() async throws {
    let frame = Self.line("""
    {"type":"user","message":{"role":"user","content":[\
    {"type":"tool_result","tool_use_id":"ordinary","is_error":true,"content":"permission denied"},\
    {"type":"tool_result","tool_use_id":"successful","is_error":false,"content":"ok"},\
    {"type":"tool_result","tool_use_id":"toolu_01K5","is_error":true,\
    "content":[{"type":"text","text":"Blocked."},{"type":"text","text":"Ask the owner."}]}]},\
    "tool_result_meta":[{"id":"toolu_01K5","non_execution_kind":"permission-rule"},\
    {"id":"successful","non_execution_kind":"permission-rule"}]}
    """)
    let messages = try await Self.messages(of: Self.claudeToolUse + frame)
    #expect(messages.count == 1)
    #expect(messages.first?.tool == "Bash")
    #expect(messages.first?.reason == "Blocked.\nAsk the owner.")
  }

  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.claude-refusal-metadata-belongs-only-to-its-correlated-error-result

  // @use-case:workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.codex-refusal-survives-byte-splits-and-is-not-repeated-after-draining
  @Test func `codex refusal survives byte splits and is not repeated after draining`() {
    let completed = Self.codexDenial
    let updated = Data(String(decoding: completed, as: UTF8.self)
      .replacingOccurrences(of: "item.completed", with: "item.updated").utf8)
    for split in 0 ... updated.count {
      var parser: any StreamParsing = StreamParser(mode: .streamJSONResult, field: nil)
      parser.consume(updated.prefix(split))
      parser.consume(updated.dropFirst(split))
      #expect(parser.takeDenials().count == 1)
      parser.consume(completed)
      parser.finish()
      #expect(parser.takeDenials().isEmpty)
    }
  }
  // @use-case:end workers.capture.a-reported-denial-becomes-a-worker-message#unit-tests.codex-refusal-survives-byte-splits-and-is-not-repeated-after-draining
}

// MARK: - Helpers

private extension AReportedDenialBecomesAWorkerMessageTests {
  static var claudeToolUse: Data {
    toolUse(id: "toolu_01K5", name: "Bash")
  }

  static var claudeDenial: Data {
    claudeToolUse + denied(id: "toolu_01K5", reason: "policy: this sandbox forbids Bash")
  }

  static var claudeResult: Data {
    line("""
    {"type":"result","subtype":"success","is_error":false,"result":"blocked",\
    "permission_denials":[{"tool_name":"Bash","tool_use_id":"toolu_01K5",\
    "tool_input":{"command":"echo hello"}}]}
    """)
  }

  static var codexDenial: Data {
    line("""
    {"type":"item.completed","item":{"id":"item_2","type":"command_execution",\
    "status":"declined","command":"echo hello","aggregated_output":\
    "approval policy disallowed sandbox approval prompt","exit_code":-1}}
    """)
  }

  static func toolUse(id: String, name: String) -> Data {
    line("""
    {"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use",\
    "id":"\(id)","name":"\(name)","input":{"command":"echo hello"}}]}}
    """)
  }

  static func denied(id: String, reason: String) -> Data {
    line("""
    {"type":"user","message":{"role":"user","content":[{"type":"tool_result",\
    "tool_use_id":"\(id)","is_error":true,"content":"\(reason)"}]},\
    "tool_result_meta":[{"id":"\(id)","non_execution_kind":"permission-rule"}]}
    """)
  }

  static func line(_ text: String) -> Data {
    Data((text + "\n").utf8)
  }

  static func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(
      forResource: name,
      withExtension: "jsonl",
      subdirectory: "Fixtures/Denials",
    ))
    return try Data(contentsOf: url)
  }

  static func messages(
    of stream: Data, ending: ProcessEvent = .exited(0),
  ) async throws -> [ConversationMessage] {
    var row = LaunchStage.minimalRow()
    row.output = .streamJSONResult
    let stage = LaunchStage(row: row, script: .init(stdout: stream, ending: ending))
    _ = try await stage.launch().settled()
    return await stage.records.read(stage.id)?.conversation?.messages ?? []
  }
}

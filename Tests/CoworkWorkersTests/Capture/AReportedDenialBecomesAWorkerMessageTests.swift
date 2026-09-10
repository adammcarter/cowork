//: @use-case:workers.capture.a_reported_denial_becomes_a_worker_message
import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The frames here are the shapes the shipped programs actually emit. The
/// claude ones were captured on 2026-09-09 from
/// `claude -p --output-format stream-json --verbose --permission-mode auto`
/// against a hook that denied Bash; the codex ones follow that binary's own
/// serialized item fields and its refusal strings.
///
/// Nothing in this suite lets an exit status stand for a denial.
@Suite("workers.capture.a_reported_denial_becomes_a_worker_message")
struct AReportedDenialBecomesAWorkerMessageTests {
  @Test func `a denied tool result becomes one message naming the tool and the reason`(
  ) async throws {
    let messages = try await Self.messages(of: Self.claudeDenial)
    #expect(messages.count == 1)
    #expect(messages.first?.kind == .denied)
    #expect(messages.first?.tool == "Bash")
    #expect(messages.first?.reason == "policy: this sandbox forbids Bash")
    #expect(messages.first?.text.contains("Bash") == true)
  }

  @Test func `the same denial named live and again in the result is recorded once`() async throws {
    let messages = try await Self.messages(of: Self.claudeDenial + Self.claudeResult)
    #expect(messages.count == 1)
    #expect(messages.first?.reason == "policy: this sandbox forbids Bash")
  }

  @Test func `a denial only the closing result names is still recorded, with no reason`(
  ) async throws {
    let messages = try await Self.messages(of: Self.claudeToolUse + Self.claudeResult)
    #expect(messages.count == 1)
    #expect(messages.first?.tool == "Bash")
    #expect(messages.first?.reason?.isEmpty == true)
  }

  @Test func `a codex item that failed on the sandbox becomes a denial`() async throws {
    let messages = try await Self.messages(of: Self.codexDenial)
    #expect(messages.count == 1)
    #expect(messages.first?.kind == .denied)
    #expect(messages.first?.tool == "echo hi > /etc/passwd")
    #expect(messages.first?.reason?.contains("read-only sandbox") == true)
  }

  @Test func `a non-zero exit with nothing reported produces no denial`() async throws {
    let messages = try await Self.messages(of: Self.claudeToolUse, ending: .exited(9))
    #expect(messages.isEmpty)
  }

  @Test func `an ordinary tool failure is not a denial`() async throws {
    let frame = Self.line("""
    {"type":"user","message":{"role":"user","content":[{"type":"tool_result",\
    "tool_use_id":"toolu_01K5","is_error":true,\
    "content":"npm ERR! test failed with exit code 1"}]}}
    """)
    #expect(try await Self.messages(of: Self.claudeToolUse + frame).isEmpty)
  }

  @Test func `a codex item that failed for an ordinary reason is not a denial`() async throws {
    let frame = Self.line("""
    {"type":"item.completed","item":{"id":"i9","type":"command_execution",\
    "status":"failed","command":"swift test","aggregated_output":"3 tests failed","exit_code":1}}
    """)
    #expect(try await Self.messages(of: frame).isEmpty)
  }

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
    "status":"failed","command":"echo hi > /etc/passwd","aggregated_output":\
    "writing is blocked by read-only sandbox; rejected by user approval settings",\
    "exit_code":1}}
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

//: @use-case:end workers.capture.a_reported_denial_becomes_a_worker_message

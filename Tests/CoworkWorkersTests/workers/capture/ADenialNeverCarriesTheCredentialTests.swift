import CoworkConfig
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.capture.a-denial-never-carries-the-credential")
struct ADenialNeverCarriesTheCredentialTests {
  // @use-case:workers.capture.a-denial-never-carries-the-credential#unit-tests.a-refused-command-is-redacted
  @Test func `a refused command is redacted`() throws {
    let denial = try #require(Self.denials(in: """
    {"type":"item.completed","item":{"id":"i1","type":"command_execution","status":"declined",\
    "command":"login \(Self.secret)","aggregated_output":"`login \(Self.secret)` rejected: no"}}
    """).first)
    #expect(denial.tool == "login \(Self.marker)")
    #expect(denial.reason == "`login \(Self.marker)` rejected: no")
  }

  // @use-case:end workers.capture.a-denial-never-carries-the-credential#unit-tests.a-refused-command-is-redacted

  // @use-case:workers.capture.a-denial-never-carries-the-credential#unit-tests.a-refusal-reason-is-redacted-through-its-json-escapes
  @Test func `a refusal reason is redacted through its JSON escapes`() throws {
    let escaped = Self.secret.replacingOccurrences(of: "/", with: "\\/")
    let denial = try #require(Self.denials(in: """
    {"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1",\
    "is_error":true,"content":"no \(escaped) here"}]},\
    "tool_result_meta":[{"id":"t1","non_execution_kind":"permission-rule"}]}
    """).first)
    #expect(denial.tool == "t1")
    #expect(denial.reason == "no \(Self.marker) here")
  }
  // @use-case:end workers.capture.a-denial-never-carries-the-credential#unit-tests.a-refusal-reason-is-redacted-through-its-json-escapes
}

private extension ADenialNeverCarriesTheCredentialTests {
  static let secret = "not-a-real/credential"
  static let marker = "[cowork-redacted-credential]"

  static func denials(in line: String) -> [StreamDenial] {
    var capture = WorkerCapture(mode: .streamJSONResult, secrets: [secret])
    _ = capture.consume(Data((line + "\n").utf8), stream: .stdout)
    return capture.takeDenials()
  }
}

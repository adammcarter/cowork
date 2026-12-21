import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("conversations.drivers.an-acp-request-needs-a-usable-id")
struct AnAcpRequestNeedsAUsableIdTests {
  // @use-case:conversations.drivers.an-acp-request-needs-a-usable-id#unit-tests.a-usable-id-is-echoed-exactly
  @Test(arguments: [#""p""#, "7", "-7", "null"])
  func `a usable id is echoed exactly`(id: String) async throws {
    let worker = MockProtocolWorker()
    let source: any SessionResultReading = ACPSessionDriver(task: "first", cwd: "/tmp")
    #expect(try await source.receive(Self.request(id), current: worker) == nil)
    let answer = try #require(await worker.writes.first)
    #expect(String(decoding: answer, as: UTF8.self).contains(#""id":\#(id),"#))
  }

  // @use-case:end conversations.drivers.an-acp-request-needs-a-usable-id#unit-tests.a-usable-id-is-echoed-exactly

  // @use-case:conversations.drivers.an-acp-request-needs-a-usable-id#unit-tests.any-other-id-fails-the-session-and-writes-nothing
  @Test(arguments: [
    "1.5", "true", "{}", "[]", "123456789012345678901234567890", "-1e999",
  ])
  func `any other id fails the session and writes nothing`(id: String) async {
    let worker = MockProtocolWorker()
    let source: any SessionResultReading = ACPSessionDriver(task: "first", cwd: "/tmp")
    await #expect(throws: SessionDriverFailure.invalidFrame) {
      try await source.receive(Self.request(id), current: worker)
    }
    #expect(await worker.writes.isEmpty)
  }

  // @use-case:end conversations.drivers.an-acp-request-needs-a-usable-id#unit-tests.any-other-id-fails-the-session-and-writes-nothing

  // @use-case:conversations.drivers.an-acp-request-needs-a-usable-id#unit-tests.a-message-json-cannot-express-is-refused
  @Test func `a message JSON cannot express is refused`() {
    #expect(throws: SessionDriverFailure.invalidFrame) {
      try SessionWire.bytes(["id": -Double.infinity])
    }
  }

  // @use-case:end conversations.drivers.an-acp-request-needs-a-usable-id#unit-tests.a-message-json-cannot-express-is-refused
}

private extension AnAcpRequestNeedsAUsableIdTests {
  static func request(_ id: String) -> Data {
    Data(#"{"jsonrpc":"2.0","id":\#(id),"method":"session/request_permission"}"#.utf8) + [10]
  }
}

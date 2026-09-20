import CoworkToolKit

//: @use-case:binary.session.acknowledges_after_rendering
import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.session.acknowledges_after_rendering")
struct AcknowledgesAfterRenderingTests {
  @Test func rendering() async throws {
    try await Self.prove()
  }
}

private extension AcknowledgesAfterRenderingTests {
  static func prove() async throws {
    for fails in [false, true] {
      let input = MemoryChannel()
      let output = MemoryChannel(room: .none)
      let daemon = MockBinaryDaemon()
      let server = toolServer(
        input: input,
        output: output,
        daemon: daemon,
        hello: ToolsRig.hello,
        handlers: [MockRenderedStatusTool()],
        acknowledgingRenderedMessages: true,
      )
      let task = Task { await server.run() }
      let request: JSON = [
        "jsonrpc": "2.0",
        "id": 1,
        "method": "tools/call",
        "params": ["name": "status", "arguments": [:]],
      ]
      try input.arrive(request.bytes() + [10])
      #expect(await eventually { output.pushAttempts > 0 })
      #expect(await daemon.acknowledgements == 0)
      if fails {
        output.fail(with: .theFarEndHasGone)
      }
      output.makeRoom()
      if fails {
        #expect(await eventually { output.releases > 0 })
      } else {
        #expect(await eventually { await daemon.acknowledgements == 1 })
      }
      input.hangUp()
      await task.value
      #expect(await daemon.acknowledgements == (fails ? 0 : 1))
    }
  }
}

//: @use-case:end binary.session.acknowledges_after_rendering

import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.wire.write-asks-preserve-legacy-decoding")
struct WriteAsksPreserveLegacyDecodingTests {
  // @use-case:tools.wire.write-asks-preserve-legacy-decoding#unit-tests.old-shapes-decode
  @Test func `old shapes decode`() throws {
    let coder = WireCoder()
    let cancel = try coder.decode(
      SessionAsk.self,
      from: "{\"cancel\":{\"_0\":\"" + ToolsRig.id + "\"}}",
    )
    guard case .cancel = cancel else { Issue.record("legacy cancel changed")
      return
    }
    let stage = try DaemonStage()
    let old = try coder.encode(SessionAsk.start(stage.request(1), row: "c"))
    guard case .start = try coder
      .decode(SessionAsk.self, from: String(decoding: old, as: UTF8.self))
    else { Issue.record("legacy start changed")
      return
    }
    let new = try coder.encode(SessionAsk.startCorrelated(
      request: "exact",
      launch: stage.request(1),
      row: "c",
    ))
    guard case let .startCorrelated(request, _, _) = try coder.decode(
      SessionAsk.self,
      from: String(decoding: new, as: UTF8.self),
    ) else { Issue.record("new start absent")
      return
    }
    #expect(request == "exact")
  }
  // @use-case:end tools.wire.write-asks-preserve-legacy-decoding#unit-tests.old-shapes-decode
}

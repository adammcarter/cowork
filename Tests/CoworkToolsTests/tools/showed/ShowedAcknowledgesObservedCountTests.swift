import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.showed.showed-acknowledges-observed-count")
struct ShowedAcknowledgesObservedCountTests {
  // @use-case:tools.showed.showed-acknowledges-observed-count#unit-tests.explicit-only
  @Test func `explicit only`() async throws {
    let daemon = MemoryToolDaemon()
    let renderer = showedMessages(daemon: daemon)
    _ = try await renderer.showed(id: ToolsRig.record.id, count: 3)
    guard case let .showed(_, id, count) = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing showed")
      return
    }
    #expect(id == ToolsRig.record.id)
    #expect(count == 3)
    #expect(!writeTools(daemon: daemon, session: "s").contains { $0.name == "showed" })
  }

  // @use-case:end tools.showed.showed-acknowledges-observed-count#unit-tests.explicit-only

  // @use-case:tools.showed.showed-acknowledges-observed-count#unit-tests.read-then-acknowledge
  @Test func `read then acknowledge`() async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    _ = try await rig.client.call(.conversation(
      request: "message",
      id: ToolsRig.record.id,
      command: .message("Hello"),
    ))
    let read = try await rig.client.call(.conversationStatus(
      request: "read",
      id: ToolsRig.record.id,
    ))
    guard case let .conversationStatus(before) = read else { Issue.record("missing view")
      await rig.close()
      return
    }
    #expect(before.unreadMessages == 1)
    let shown = try await showedMessages(daemon: rig.client).showed(
      id: ToolsRig.record.id,
      count: before.journal.messages.count,
    )
    guard case let .conversationStatus(after) = shown else { Issue.record("missing shown view")
      await rig.close()
      return
    }
    #expect(after.unreadMessages == 0)
    await rig.close()
  }
  // @use-case:end tools.showed.showed-acknowledges-observed-count#unit-tests.read-then-acknowledge
}

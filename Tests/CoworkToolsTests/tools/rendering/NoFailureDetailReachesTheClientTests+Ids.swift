import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport
import Testing
import TestSupport
@testable import CoworkTools

extension NoFailureDetailReachesTheClientTests {
  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-launch-that-fails-after-its-record-names-it
  @Test
  func `a launch that fails after its record exists is answered with that record's id`(
  ) async throws {
    let stage = try DaemonStage(script: .init(refusal: .noSuchExecutable(Self.absent)))
    let rig = try await WriteToolsRig.open(stage: stage)
    let writes = writeTools(daemon: rig.client, session: "s_one")
    let start = try #require(writes.first { $0.name == "dispatch_start" } as? any TaskAdmitting)

    let called = await start.call(arguments: Self.launch)
    let admitted = await start.admit(arguments: Self.launch)

    let ids = try await Set(stage.records.list().map(\.id.value))
    guard case let .answered(asTask) = admitted else {
      Issue.record("the refused launch was admitted as a task")
      await rig.close()
      return
    }
    let texts = [called, asTask].map { $0.value["content"][0]["text"].string ?? "" }
    #expect(ids.count == 2)
    #expect(Set(texts) == Set(ids.map { "fault: spawn.no_such_executable id=" + $0 }), "\(texts)")
    await rig.close()
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-launch-that-fails-after-its-record-names-it

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-launch-refused-before-its-record-names-nothing
  @Test
  func `a launch refused before any record exists names no id`() async throws {
    let rig = try await WriteToolsRig.open()
    let writes = writeTools(daemon: rig.client, session: "s_one")
    let start = try #require(writes.first { $0.name == "dispatch_start" })

    var arguments = try #require(Self.launch.object)
    arguments["backend"] = "nothing-configures-this"
    let refused = await start.call(arguments: .object(arguments))

    let text = refused.value["content"][0]["text"].string ?? ""
    #expect(refused.value["isError"] == true)
    #expect(!text.contains(" id="), "\(text)")
    #expect(try await rig.stage.records.list().isEmpty)
    await rig.close()
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-launch-refused-before-its-record-names-nothing

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-cancel-of-another-sessions-dispatch-names-it
  @Test
  func `a cancel of another session's dispatch is answered with that dispatch's id`(
  ) async throws {
    let rig = try await WriteToolsRig.open()
    let other = try await Self.secondSession(on: rig)
    let mine = writeTools(daemon: rig.client, session: "s_one")
    let theirs = writeTools(daemon: other.client, session: "s_two")
    let start = try #require(mine.first { $0.name == "dispatch_start" })
    let cancel = try #require(theirs.first { $0.name == "dispatch_cancel" })

    let started = await start.call(arguments: Self.launch)
    let id = try #require(started.value["structuredContent"]["id"].string)
    let refused = await cancel.call(arguments: ["id": .string(id)])

    #expect(refused.value["content"][0]["text"] == .string("refused: cancel.not_owned id=" + id))
    await other.client.close()
    other.pair.theyHangUp()
    await rig.close()
  }
  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-cancel-of-another-sessions-dispatch-names-it
}

private extension NoFailureDetailReachesTheClientTests {
  static let absent = "/Users/someone/bin/absent"

  static let launch: JSON = [
    "backend": "c", "task": "Work", "intent": "Name the dispatch", "workspace": .null,
  ]

  /// A second session on the rig's daemon, attached as somebody else.
  struct SecondSession {
    let client: any DaemonCalling
    let pair: SocketPair
  }

  static func secondSession(on rig: WriteToolsRig) async throws -> SecondSession {
    let pair = SocketPair()
    let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    await rig.rig.acceptor.hand(SocketSession(
      over: DescriptorChannel(descriptor: pair.mine),
      clock: ManualClock(),
    ))
    _ = try await client.attach(rig.stage.hello(session: "s_two", pid: 901))
    return SecondSession(client: client, pair: pair)
  }
}

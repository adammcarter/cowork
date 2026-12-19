import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.wire.daemon-client-correlates-answers", .timeLimit(.minutes(1)))
struct DaemonClientCorrelatesAnswersTests {
  // @use-case:tools.wire.daemon-client-correlates-answers#unit-tests.hello-and-out-of-order-answers
  @Test func `hello and out of order answers`() async throws {
    let channel = MemoryChannel()
    let client = daemonClient(over: channel)
    let attach = Task { try await client.attach(ToolsRig.hello) }
    #expect(await channel.until { $0.lines.count == 1 })
    #expect(try WireCoder().decode(SessionHello.self, from: channel.lines[0]) == ToolsRig.hello)
    try channel.arrive(WireCoder().encode(Greeting.serving(notes: [], resuming: [])) + [10])
    _ = try await attach.value
    let first = Task { try await client.call(.status(request: "first", id: ToolsRig.id)) }
    let second = Task { try await client.call(.status(request: "second", id: ToolsRig.id)) }
    #expect(await channel.until { $0.lines.count == 3 })
    try channel.arrive(WireCoder().encode(SessionAnswer(
      request: "second",
      result: .failed(DaemonRefusal.answerTooLarge.said),
    )) + [10])
    try channel.arrive(WireCoder().encode(SessionAnswer(
      request: "first",
      result: .failed(DaemonRefusal.cursorInvalid("").said),
    )) + [10])
    guard case let .failed(said) = try await first.value,
          said == DaemonRefusal.cursorInvalid("").said
    else { Issue.record("wrong first reply")
      return
    }
    guard case let .failed(said) = try await second.value,
          said == DaemonRefusal.answerTooLarge.said
    else { Issue.record("wrong second reply")
      return
    }
    await client.close()
    #expect(channel.releases == 1)
  }

  // @use-case:end tools.wire.daemon-client-correlates-answers#unit-tests.hello-and-out-of-order-answers

  // @use-case:tools.wire.daemon-client-correlates-answers#unit-tests.refused-greeting-and-eof
  @Test func `refused greeting and EOF`() async throws {
    let channel = MemoryChannel()
    let client = daemonClient(over: channel)
    let attach = Task { try await client.attach(ToolsRig.hello) }
    #expect(await channel.until { $0.lines.count == 1 })
    try channel.arrive(WireCoder().encode(Greeting.refused(message: "no", status: 1)) + [10])
    await #expect(throws: (any Error).self) { try await attach.value }
    await client.close()
  }

  // @use-case:end tools.wire.daemon-client-correlates-answers#unit-tests.refused-greeting-and-eof

  // @use-case:tools.wire.daemon-client-correlates-answers#unit-tests.read-tools-cross-the-real-daemon-wire
  @Test func `read tools cross the real daemon wire`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let pair = SocketPair()
    let serverChannel = DescriptorChannel(descriptor: pair.mine)
    let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    await rig.acceptor.hand(SocketSession(over: serverChannel, clock: ManualClock()))
    _ = try await client.attach(stage.hello())
    let record = WaitStage.record(WaitStage.mint())
    try await stage.records.create(record)
    let handlers = readTools(daemon: client, session: stage.hello().origin.session)
    let status = try #require(handlers.first { $0.name == "dispatch_status" })
    let result = await status.call(arguments: ["id": .string(record.id.value)])
    #expect(result.value["isError"] == false)
    #expect(result.value["structuredContent"]["id"] == .string(record.id.value))
    let list = try #require(handlers.first { $0.name == "dispatch_list" })
    let listed = await list.call(arguments: ["scope": "global"])
    #expect(listed.value["isError"] == false)
    await client.close()
    pair.theyHangUp()
    await rig.stop(task)
  }

  // @use-case:end tools.wire.daemon-client-correlates-answers#unit-tests.read-tools-cross-the-real-daemon-wire

  // @use-case:tools.wire.daemon-client-correlates-answers#unit-tests.cancelled-and-disconnected-reads-release-continuations
  @Test func `cancelled and disconnected reads release continuations`() async throws {
    let channel = MemoryChannel()
    let client = daemonClient(over: channel)
    let opening = Task { try await client.attach(ToolsRig.hello) }
    #expect(await channel.until { $0.lines.count == 1 })
    try channel.arrive(WireCoder().encode(Greeting.serving(notes: [], resuming: [])) + [10])
    _ = try await opening.value
    let first = Task { try await client.call(.wait(
      request: "cancel",
      id: ToolsRig.id,
      milliseconds: 60000,
    )) }
    #expect(await channel.until { $0.lines.count == 2 })
    first.cancel()
    await #expect(throws: (any Error).self) { try await first.value }
    try channel.arrive(WireCoder().encode(SessionAnswer(
      request: "cancel",
      result: .failed(DaemonRefusal.answerTooLarge.said),
    )) + [10])
    let second = Task { try await client.call(.status(request: "live", id: ToolsRig.id)) }
    #expect(await channel.until { $0.lines.count == 3 })
    channel.hangUp()
    await #expect(throws: (any Error).self) { try await second.value }
    await client.close()
  }
  // @use-case:end tools.wire.daemon-client-correlates-answers#unit-tests.cancelled-and-disconnected-reads-release-continuations
}

import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.connection.a-deliberately-stopped-daemon-stays-stopped", .timeLimit(.minutes(1)))
struct ADeliberatelyStoppedDaemonStaysStoppedTests {
  // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.not-followed-while-nobody-asks
  @Test func `a daemon that left on purpose is not followed while nobody asks`() async {
    let first = MockBinaryDaemon()
    let connector = MockDaemonConnector([MockBinaryDaemon()])
    let daemon = await follow(first, through: connector)
    let watching = await daemon.watcher()

    await first.leave()
    await watching?.value

    #expect(await daemon.isDormant)
    #expect(await connector.connects == 0)
    await daemon.close()
  }

  // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.not-followed-while-nobody-asks

  // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.the-next-call-connects
  @Test func `the next call connects with the first hello and is answered there`() async throws {
    let next = MockBinaryDaemon()
    let first = MockBinaryDaemon()
    let connector = MockDaemonConnector([next])
    let daemon = await follow(first, through: connector)
    let watching = await daemon.watcher()
    await first.leave()
    await watching?.value

    _ = try await daemon.call(Self.ask)

    var attempts = connector.attempts.makeAsyncIterator()
    #expect(await attempts.next() == ToolsRig.hello)
    #expect(await connector.connects == 1)
    #expect(await next.asks == 1)
    #expect(await !daemon.isDormant)
    await daemon.close()
  }

  // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.the-next-call-connects

  // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-task-poll-is-the-next-call
  @Test func `a host's poll of a live task after a stop brings a daemon back`() async throws {
    let next = MockBinaryDaemon()
    let first = MockBinaryDaemon()
    let connector = MockDaemonConnector([next])
    let daemon = await follow(first, through: connector)
    let watching = await daemon.watcher()
    await first.leave()
    await watching?.value

    _ = try await daemon.call(.readTask(request: "poll", task: "task-1"))

    #expect(await connector.connects == 1)
    #expect(await next.asks == 1)
    await daemon.close()
  }

  // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-task-poll-is-the-next-call

  // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.the-next-daemon-adopts-what-the-stop-left
  @Test func `a detached worker a stop left running ends with its answer under the next daemon`(
  ) async throws {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    let pid = processes.start(birth: Self.birth)
    try await stage.records.create(Self.detached(stage, pid: pid))
    try await stage.output.append(Data(Self.turn.utf8), to: .stdout, of: DaemonStage.id(1))
    let stopped = DaemonRig(stage: stage, processes: processes)
    let (first, _) = stopped.start()
    let told = await stopped.attach()
    await told.greeted()
    await processes.observing(atLeast: 1)

    await stopped.stop(first)

    #expect(await told.notices == ["cowork was stopped"])
    #expect(processes.isAlive(pid))
    #expect(!processes.wasDelivered(SIGTERM, to: pid))
    #expect(try await stage.records.read(DaemonStage.id(1))?.ending == nil)

    let next = DaemonRig(stage: stage, processes: processes)
    let (second, _) = next.start()
    let polled = await next.attach()
    await polled.greeted()
    await processes.observing(atLeast: 2)
    processes.exit(pid, code: 0)

    #expect(await stage.completed(1))
    let ending = try #require(try await stage.records.read(DaemonStage.id(1))?.ending)
    #expect(ending.state == .succeeded)
    #expect(ending.answer == "391")
    await polled.hangUp()
    await next.stop(second)
  }

  // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.the-next-daemon-adopts-what-the-stop-left

  // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-silent-end-is-followed-at-once
  @Test func `a link that ends with no word from its daemon is followed at once`() async {
    let first = MockBinaryDaemon()
    let connector = MockDaemonConnector([MockBinaryDaemon()])
    let daemon = await follow(first, through: connector)
    let watching = await daemon.watcher()

    await first.hangUp()
    await watching?.value
    var attempts = connector.attempts.makeAsyncIterator()

    #expect(await attempts.next() == ToolsRig.hello)
    #expect(await !daemon.isDormant)
    await daemon.close()
  }

  // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-silent-end-is-followed-at-once

  // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-given-up-connect-asks-what-it-started-to-retire
  @Test func `a connect given up after it started a daemon asks that daemon to retire`() async {
    let host = MockBinaryConnection(absences: 1, holdingStart: true)
    let connector = SessionConnector(host: host, delay: .zero)
    let connecting = Task { try await connector.connect(ToolsRig.hello) }
    #expect(await host.until { $0.starts == 1 })

    connecting.cancel()
    await host.releaseStart()

    await #expect(throws: CancellationError.self) { try await connecting.value }
    #expect(await host.daemon.retireAsks == 1)
    #expect(await host.daemon.closes == 1)
  }

  // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-given-up-connect-asks-what-it-started-to-retire

  // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-daemon-that-already-ended-is-not-asked
  @Test func `a daemon that already ended is not asked to retire`() async {
    let host = MockBinaryConnection(absences: 1, exitStatus: 1, holdingStart: true)
    let connector = SessionConnector(host: host, delay: .zero)
    let connecting = Task { try await connector.connect(ToolsRig.hello) }
    #expect(await host.until { $0.starts == 1 })

    connecting.cancel()
    await host.releaseStart()

    await #expect(throws: CancellationError.self) { try await connecting.value }
    #expect(await host.daemon.retireAsks == 0)
    #expect(await host.daemon.hellos.isEmpty)
  }

  // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-daemon-that-already-ended-is-not-asked

  // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-connect-given-up-first-starts-nothing
  @Test func `a connect given up before it starts anything starts nothing`() async {
    let host = MockBinaryConnection(absences: Int.max)
    let connector = SessionConnector(host: host, delay: .zero)
    let connecting = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await connector.connect(ToolsRig.hello)
    }

    await #expect(throws: CancellationError.self) { try await connecting.value }
    #expect(await host.starts == 0)
    #expect(await host.daemon.retireAsks == 0)
  }

  // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-connect-given-up-first-starts-nothing

  // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.the-notice-ends-the-link-on-purpose
  @Test func `a link whose daemon said it was leaving ends on purpose`() async throws {
    let channel = MemoryChannel()
    let client = try await attached(over: channel)

    try channel.arrive(WireCoder().encode(Greeting.leaving(reason: "cowork was stopped")) + [10])
    channel.hangUp()

    #expect(await client.ended() == .leftOnPurpose)
    await client.close()
  }

  // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.the-notice-ends-the-link-on-purpose

  // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-hang-up-alone-is-a-loss
  @Test func `a link whose daemon hung up without a word is lost`() async throws {
    let channel = MemoryChannel()
    let client = try await attached(over: channel)

    channel.hangUp()

    #expect(await client.ended() == .lost)
    await client.close()
  }

  // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-hang-up-alone-is-a-loss

  // @use-case:binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-stop-crosses-the-real-wire
  @Test func `a stopped daemon's notice crosses the real wire`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let pair = SocketPair()
    let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    pair.disown(pair.mine)
    let daemonEnd = DescriptorChannel(descriptor: pair.mine, owning: true)
    await rig.acceptor.hand(SocketSession(over: daemonEnd, clock: ManualClock()))
    _ = try await client.attach(stage.hello())

    await rig.stop(task)

    #expect(await client.ended() == .leftOnPurpose)
    await client.close()
  }
  // @use-case:end binary.connection.a-deliberately-stopped-daemon-stays-stopped#unit-tests.a-stop-crosses-the-real-wire
}

private extension ADeliberatelyStoppedDaemonStaysStoppedTests {
  static let ask = SessionAsk.status(request: "r", id: "d_status")
  static let birth = ProcessStartTime(seconds: 100, microseconds: 1)

  /// A codex turn that ends with its answer.
  static var turn: String {
    [
      #"{"type":"thread.started","thread_id":"thread-1"}"#,
      #"{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"391"}}"#,
      #"{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}"#,
    ].joined(separator: "\n") + "\n"
  }

  /// A worker its caller asked to run detached, left running by a daemon.
  static func detached(_ stage: DaemonStage, pid: Int32) -> Record {
    var record = stage.leftRunning(1)
    record.pid = pid
    record.processStartTime = birth
    record.outputRule = "stream_json_result"
    record.verdictRule = "exit_code"
    record.launchFacts = LaunchFacts(
      backendFingerprint: "cw-fp-test",
      workers: "detached",
      attachmentProvenance: .explicit,
    )
    return record
  }

  func follow(
    _ first: MockBinaryDaemon,
    through connector: MockDaemonConnector,
  ) async -> ReconnectingDaemon {
    await ReconnectingDaemon.following(
      first,
      hello: ToolsRig.hello,
      connector: connector,
    )
  }

  /// A client the far end has greeted as served.
  func attached(over channel: MemoryChannel) async throws -> any DaemonLink {
    let client = daemonClient(over: channel)
    let attach = Task { try await client.attach(ToolsRig.hello) }
    #expect(await channel.until { $0.lines.count == 1 })
    try channel.arrive(WireCoder().encode(Greeting.serving(notes: [], resuming: [])) + [10])
    _ = try await attach.value
    return client
  }
}

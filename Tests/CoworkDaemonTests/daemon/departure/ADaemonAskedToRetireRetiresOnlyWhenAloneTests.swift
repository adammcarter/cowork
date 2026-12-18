import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTools
@testable import CoworkTransport

@Suite("daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone", .timeLimit(.minutes(1)))
struct ADaemonAskedToRetireRetiresOnlyWhenAloneTests {
  // @use-case:daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#unit-tests.alone-it-retires
  @Test func `a daemon whose only session asks it to retire retires`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")
    let session = await stage.attach(stage.hello())
    await session.greeted()

    await session.ask(.retireIfAlone(request: "r"))
    let answer = await session.answer(for: "r")

    #expect(Self.retired(answer))
    #expect(await stage.daemon.attachments.retiring != nil)
    await session.hangUp()
    await stage.stop(running)
  }

  // @use-case:end daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#unit-tests.alone-it-retires

  // @use-case:daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#unit-tests.another-session-keeps-it
  @Test func `a daemon with another session attached refuses to retire`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")
    let other = await stage.attach(stage.hello(session: "s_two"))
    await other.greeted()
    let session = await stage.attach(stage.hello())
    await session.greeted()

    await session.ask(.retireIfAlone(request: "r"))
    let answer = await session.answer(for: "r")

    #expect(!Self.retired(answer))
    if case let .unavailable(message)? = answer?.result {
      #expect(message.hasPrefix("retire.in_use"))
    } else {
      Issue.record("expected a refusal by name, got \(String(describing: answer?.result))")
    }
    #expect(await stage.daemon.attachments.retiring == nil)
    await stage.stop(running)
  }

  // @use-case:end daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#unit-tests.another-session-keeps-it

  // @use-case:daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#unit-tests.one-decision
  @Test func `retiring and attaching are decided in one place, so neither slips past the other`(
  ) async throws {
    let attachments = Attachments()
    try await attachments.attach(DaemonStage().hello())
    let late = try DaemonStage().hello(session: "s_two")

    #expect(await attachments.retireIfAlone(because: "asked to"))
    #expect(await attachments.attach(late) == false)

    let shared = Attachments()
    try await shared.attach(DaemonStage().hello())
    await shared.attach(late)
    #expect(await shared.retireIfAlone(because: "asked to") == false)
    #expect(await shared.retiring == nil)
  }

  // @use-case:end daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#unit-tests.one-decision

  // @use-case:daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#unit-tests.late-arrival-told-retiring
  @Test func `a session past the door when the daemon retires is told it is retiring, not attached`(
  ) async throws {
    let stage = try DaemonStage()
    let late = stage.hello(session: "s_two")
    let session = MemorySession(saying: late)
    await stage.daemon.attachments.retire(because: "asked to")

    let admitted = await stage.daemon.admit(late, on: session)

    #expect(!admitted)
    #expect(await Self.toldRetiring(session.greetings))
    #expect(await session.closes == 1)
  }

  // @use-case:end daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#unit-tests.late-arrival-told-retiring

  // @use-case:daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#unit-tests.across-the-real-wire
  @Test func `the ask and its answer cross the real wire`() async throws {
    let stage = try DaemonStage()
    let rig = DaemonRig(stage: stage)
    let (task, _) = rig.start()
    let pair = SocketPair()
    let client = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    pair.disown(pair.mine)
    let daemonEnd = DescriptorChannel(descriptor: pair.mine, owning: true)
    await rig.acceptor.hand(SocketSession(over: daemonEnd, clock: ManualClock()))
    _ = try await client.attach(stage.hello())

    let answer = try await client.call(.retireIfAlone(request: "r"))

    #expect(Self.retired(SessionAnswer(request: "r", result: answer)))
    #expect(await rig.daemon.attachments.retiring != nil)
    await client.close()
    await rig.stop(task)
  }
  // @use-case:end daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#unit-tests.across-the-real-wire
}

private extension ADaemonAskedToRetireRetiresOnlyWhenAloneTests {
  static func toldRetiring(_ greetings: [Greeting]) -> Bool {
    guard greetings.count == 1, case .retiring = greetings[0] else { return false }
    return true
  }

  static func retired(_ answer: SessionAnswer?) -> Bool {
    guard case .retired? = answer?.result else { return false }
    return true
  }
}

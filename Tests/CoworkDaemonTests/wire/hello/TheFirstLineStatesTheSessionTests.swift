import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// The daemon's own pid, working directory and environment are the DAEMON's,
/// and a record stamped from them would say every dispatch on the machine came
/// from one place. So the session states who it is and the daemon stamps
/// records with what it was told — nothing else.
@Suite("wire.hello.the-first-line-states-the-session", .timeLimit(.minutes(1)))
struct TheFirstLineStatesTheSessionTests {
  // @use-case:wire.hello.the-first-line-states-the-session#unit-tests.every-field-is-the-session-s-own-and-none-comes-from-this-process
  @Test func `every field is the session's own and none comes from this process`() {
    let stated = MockStatedProcess(
      processID: 4242,
      workingDirectory: "/somewhere/else",
      environment: ["COWORK_SESSION": "s_stated", "PATH": "/nowhere"],
      executablePath: "/opt/elsewhere/cowork",
    )

    let hello = Introduction(
      of: stated,
      naming: MockNamedBuilds(["/opt/elsewhere/cowork": "sha-x"]),
    )
    .hello(recordsPath: "/records", configurationPath: "/config/config.toml")

    #expect(hello.processID == 4242)
    #expect(hello.workingDirectory == "/somewhere/else")
    #expect(hello.environment["PATH"] == "/nowhere")
    #expect(hello.executablePath == "/opt/elsewhere/cowork")
    #expect(hello.build == "sha-x")
    #expect(hello.recordsPath == "/records")
    #expect(hello.configurationPath == "/config/config.toml")
  }

  // @use-case:end wire.hello.the-first-line-states-the-session#unit-tests.every-field-is-the-session-s-own-and-none-comes-from-this-process

  // @use-case:wire.hello.the-first-line-states-the-session#unit-tests.what-is-read-back-over-a-real-connection-is-what-was-said
  @Test func `what is read back over a real connection is what was said`() async throws {
    let pair = SocketPair()
    let said = Introduction(
      of: MockStatedProcess(processID: 77, workingDirectory: "/work/theirs"),
      naming: MockNamedBuilds(otherwise: "sha-theirs"),
    ).hello(recordsPath: "/their/records", configurationPath: "/their/config.toml")
    try await pair.theySay(StatedHello.line(said))

    let session = SocketSession(
      over: DescriptorChannel(descriptor: pair.mine),
      clock: ManualClock(),
    )
    let heard = try await session.hello()
    await session.close()

    #expect(heard == said, "byte for byte what the session stated")
  }

  // @use-case:end wire.hello.the-first-line-states-the-session#unit-tests.what-is-read-back-over-a-real-connection-is-what-was-said

  // @use-case:wire.hello.the-first-line-states-the-session#unit-tests.who-the-work-is-filed-under
  @Test(arguments: [
    ("a session naming a lineage is filed under it", "s_named", "s_named"),
    ("a session naming none is filed under its own process", nil, "pid-900"),
    ("an empty lineage is no lineage", "", "pid-900"),
  ]) func `who the work is filed under`(_ what: String, lineage: String?, session: String) {
    let hello = StatedHello.says(session: lineage, pid: 900)

    #expect(hello.origin.session == session, "\(what)")
  }

  // @use-case:end wire.hello.the-first-line-states-the-session#unit-tests.who-the-work-is-filed-under

  // @use-case:wire.hello.the-first-line-states-the-session#unit-tests.a-connection-that-hangs-up-before-its-first-newline-becomes-no-session
  @Test func `a connection that hangs up before its first newline becomes no session`() async {
    let channel = MemoryChannel()
    channel.arrive(Array("{\"processID\":1".utf8))
    channel.hangUp()

    await #expect(throws: AttachRefusal.hungUpBeforeSayingWhoItWas) {
      try await SocketSession(
        over: channel,
        clock: ManualClock(),
        failures: MemoryFailureReporter(),
      ).hello()
    }
  }
  // @use-case:end wire.hello.the-first-line-states-the-session#unit-tests.a-connection-that-hangs-up-before-its-first-newline-becomes-no-session
}

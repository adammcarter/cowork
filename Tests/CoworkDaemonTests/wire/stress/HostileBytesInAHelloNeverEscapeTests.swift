import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Everything a session says is DATA, everywhere it goes. A newline in a working
/// directory that became a second message would be an ask nobody made; a value
/// that arrived shortened would be a record filed under the wrong name.
///
/// Over a REAL connection, because framing is the rule under test and a fake
/// handed a whole line cannot break it.
///
/// **Every channel opened here is let go**, and at this many rounds that is not
/// tidiness: a channel reads on a thread of its own, and a soak that opens
/// hundreds and closes none runs the process out of threads — measured here on
/// 2026-09-06, at 85 of them, with every queued piece of work stranded.
@Suite("wire.stress.hostile-bytes-in-a-hello-never-escape", .timeLimit(.minutes(1)))
struct HostileBytesInAHelloNeverEscapeTests {
  // @use-case:wire.stress.hostile-bytes-in-a-hello-never-escape#unit-tests.every-field-arrives-byte-identical-whatever-is-in-it
  @Test(.soak) func `every field arrives byte-identical, whatever is in it`() async throws {
    for hostile in Hostile.strings {
      let said = Self.hello(carrying: hostile)

      let heard = try await roundTripped(said)

      #expect(heard == said, "\(Self.readable(hostile)) survived every field")
    }
  }

  // @use-case:end wire.stress.hostile-bytes-in-a-hello-never-escape#unit-tests.every-field-arrives-byte-identical-whatever-is-in-it

  // @use-case:wire.stress.hostile-bytes-in-a-hello-never-escape#unit-tests.a-newline-inside-a-value-never-becomes-a-second-message
  @Test(.soak) func `a newline inside a value never becomes a second message`() async throws {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine)
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    let said = Self.hello(carrying: "one\ntwo\r\nthree\n")

    async let first = session.hello()
    try await pair.theySay(StatedHello.line(said))
    #expect(try await first == said)

    /// The NEXT message is the next thing sent, not the tail of the last one:
    /// if a newline in a value had ended the line, what follows would arrive as
    /// the remains of the hello instead of as this ask.
    let asks = await session.asks()
    let cancelling = DaemonStage.id(1)
    try await pair.theySay(
      WireCoder().encode(SessionAsk.cancel(cancelling)) + [UInt8(ascii: "\n")],
    )
    var seen: [DispatchID] = []
    for await ask in asks {
      guard case let .cancel(which) = ask else { continue }
      seen.append(which)
      break
    }

    #expect(seen == [cancelling], "one hello and one ask, not three of something else")
    #expect(await session.refusalCount == 0, "and nothing on the way was refused")
    await channel.letGo()
  }

  // @use-case:end wire.stress.hostile-bytes-in-a-hello-never-escape#unit-tests.a-newline-inside-a-value-never-becomes-a-second-message

  // @use-case:wire.stress.hostile-bytes-in-a-hello-never-escape#unit-tests.what-the-daemon-says-back-is-one-line-too
  @Test(.soak) func `what the daemon says back is one line too`() async {
    for hostile in Hostile.strings {
      let pair = SocketPair()
      let channel = DescriptorChannel(descriptor: pair.mine)
      let session = SocketSession(
        over: channel,
        clock: ManualClock(),
        failures: MemoryFailureReporter(),
      )
      let greeting = Greeting.refused(message: "no: \(hostile)", status: 3)
      let listening = Overheard(on: pair.theirs)

      async let arrived = listening.lines(1)
      await session.say(greeting)
      let lines = await arrived
      await channel.letGo()

      #expect(lines.count == 1, "\(Self.readable(hostile)) is still one line")
      let read = try? WireCoder().decode(Greeting.self, from: lines.first ?? "")
      #expect(read == greeting, "and it decodes back to exactly what was said")
    }
  }

  // @use-case:end wire.stress.hostile-bytes-in-a-hello-never-escape#unit-tests.what-the-daemon-says-back-is-one-line-too

  // @use-case:wire.stress.hostile-bytes-in-a-hello-never-escape#unit-tests.a-hostile-hello-is-data-everywhere-it-goes-many-times-over
  @Test(.soak) func `a hostile hello is data everywhere it goes, many times over`() async throws {
    for round in 1 ... 20 {
      let said = Self.everythingHostile(round: round)

      let heard = try await roundTripped(said)

      #expect(heard == said, "round \(round)")
      #expect(
        heard.origin.session == Self.hostileLineage,
        "nothing in it is interpreted: it is the name the session gave, verbatim",
      )
    }
  }
  // @use-case:end wire.stress.hostile-bytes-in-a-hello-never-escape#unit-tests.a-hostile-hello-is-data-everywhere-it-goes-many-times-over
}

// MARK: - Helpers

private extension HostileBytesInAHelloNeverEscapeTests {
  /// The lineage a session names itself by, spelled to look like something a
  /// shell or a terminal would act on. It is a name and nothing else.
  static let hostileLineage = "s_$(touch /tmp/never)\u{202E}"

  /// The same hello over a real connection, read back by the daemon's own side.
  /// The channel is let go whichever way this goes.
  func roundTripped(_ said: SessionHello) async throws -> SessionHello {
    let pair = SocketPair()
    let line = try StatedHello.line(said)
    let channel = DescriptorChannel(descriptor: pair.mine)
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )

    async let heard = session.hello()
    await pair.theySay(line)
    let got: Result<SessionHello, any Error>
    do {
      got = try await .success(heard)
    } catch {
      got = .failure(error)
    }
    await channel.letGo()

    return try got.get()
  }

  /// One hostile string in every field of a hello at once.
  static func hello(carrying hostile: String) -> SessionHello {
    SessionHello(
      processID: 4242,
      workingDirectory: hostile,
      environment: [SessionHello.lineageVariable: hostile, hostile: hostile, "PATH": hostile],
      recordsPath: hostile,
      configurationPath: hostile,
      build: hostile,
      executablePath: hostile,
    )
  }

  /// Every hostile string in the corpus, as a name and as a value, all at once.
  static func everythingHostile(round: Int) -> SessionHello {
    var environment: [String: String] = [:]
    for (number, hostile) in Hostile.strings.enumerated() {
      environment["NAME_\(number)"] = hostile
      environment[hostile] = "value \(number) round \(round)"
    }
    environment[SessionHello.lineageVariable] = hostileLineage
    return SessionHello(
      processID: 4242,
      workingDirectory: "/work/`whoami`",
      environment: environment,
      recordsPath: "/records",
      configurationPath: "/config.toml",
      build: "sha-hostile",
      executablePath: "/opt/'cowork'",
    )
  }

  /// A hostile string named in a way a failure message can carry: the string
  /// itself would break the report the same way it is meant not to break a wire.
  static func readable(_ hostile: String) -> String {
    "the \(hostile.utf8.count)-byte case \(hostile.debugDescription)"
  }
}

import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Where the connecting build lives was added to the hello after there were
/// already builds in the wild without it. One that never had the field must
/// still attach — and, having said nothing about where it lives, is a stray
/// rather than the install, which is the safe reading of not knowing.
@Suite("wire.hello.a-hello-written-before-a-field-existed-still-decodes")
struct AHelloWrittenBeforeAFieldExistedStillDecodesTests {
  // @use-case:wire.hello.a-hello-written-before-a-field-existed-still-decodes#unit-tests.a-hello-without-a-path-decodes-and-the-path-reads-as-absent
  @Test(arguments: [
    ("the field absent altogether", ""),
    ("the field present and null", "\"executablePath\":null,"),
  ]) func `a hello without a path decodes, and the path reads as absent`(
    _ what: String, spelling: String,
  ) throws {
    let line = """
    {\(spelling)"processID":900,"workingDirectory":"/w","environment":{},\
    "recordsPath":"/records","configurationPath":"/c.toml","build":"sha-old"}
    """

    let hello = try WireCoder().decode(SessionHello.self, from: line)

    #expect(hello.executablePath == nil, "\(what)")
    #expect(hello.build == "sha-old", "and everything it did say is still there")
  }

  // @use-case:end wire.hello.a-hello-written-before-a-field-existed-still-decodes#unit-tests.a-hello-without-a-path-decodes-and-the-path-reads-as-absent

  // @use-case:wire.hello.a-hello-written-before-a-field-existed-still-decodes#unit-tests.fields-the-reader-has-never-heard-of-are-ignored-rather-than-refused
  @Test func `fields the reader has never heard of are ignored rather than refused`() throws {
    let line = """
    {"processID":900,"workingDirectory":"/w","environment":{},"recordsPath":"/records",\
    "configurationPath":"/c.toml","build":"sha","somethingNewer":{"deeply":["nested"]}}
    """

    let hello = try WireCoder().decode(SessionHello.self, from: line)

    #expect(hello.processID == 900)
  }

  // @use-case:end wire.hello.a-hello-written-before-a-field-existed-still-decodes#unit-tests.fields-the-reader-has-never-heard-of-are-ignored-rather-than-refused

  // @use-case:wire.hello.a-hello-written-before-a-field-existed-still-decodes#unit-tests.an-absent-path-is-not-the-install-so-such-a-build-never-retires-the-daemon
  @Test func `an absent path is not the install, so such a build never retires the daemon`()
    async throws
  {
    let stage = try DaemonStage()
    let running = stage.start()

    let session = await stage.attach(
      stage.hello(build: "sha-something-older", executablePath: nil),
    )
    #expect(await eventually { await session.greeting != nil })

    guard case let .refused(message, _) = await session.greeting else {
      Issue.record("a build that names no path must not retire anything")
      await stage.stop(running)
      return
    }
    #expect(message.contains("an unknown path"))
    #expect(await stage.daemon.attachments.retiring == nil)
    await stage.stop(running)
  }

  // @use-case:end wire.hello.a-hello-written-before-a-field-existed-still-decodes#unit-tests.an-absent-path-is-not-the-install-so-such-a-build-never-retires-the-daemon

  // @use-case:wire.hello.a-hello-written-before-a-field-existed-still-decodes#unit-tests.a-hello-with-a-path-present-and-empty-is-still-not-this-daemon-s-own-path
  @Test func `a hello with a path present and empty is still not this daemon's own path`()
    async throws
  {
    let stage = try DaemonStage()
    let running = stage.start()

    let session = await stage.attach(stage.hello(build: "sha-other", executablePath: ""))
    #expect(await eventually { await session.greeting != nil })

    #expect(await stage.daemon.attachments.retiring == nil)
    await stage.stop(running)
  }
  // @use-case:end wire.hello.a-hello-written-before-a-field-existed-still-decodes#unit-tests.a-hello-with-a-path-present-and-empty-is-still-not-this-daemon-s-own-path
}
